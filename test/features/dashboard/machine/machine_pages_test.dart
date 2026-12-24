import 'package:brainiac_plus/core/platform/shell_service.dart';
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/core/services/process_runner.dart';
import 'package:brainiac_plus/core/l10n/l10n.dart';
import 'package:brainiac_plus/features/dashboard/widgets/machine/machine_l10n.dart';
import 'package:flutter/foundation.dart';
import 'package:brainiac_plus/features/dashboard/controllers/gpu_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/machine_history_provider.dart';
import 'package:brainiac_plus/features/dashboard/controllers/process_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/storage_controller.dart';
import 'package:brainiac_plus/features/dashboard/controllers/system_metrics_provider.dart';
import 'package:brainiac_plus/features/dashboard/screens/cpu_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/screens/disk_detail_screen.dart';
import 'package:brainiac_plus/features/dashboard/screens/ram_detail_screen.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'machine_fakes.dart';

import '../../../support/find_tooltip.dart';

/// `ps` from a script; a kill is recorded, never sent.
class _PsShell implements ShellService {
  final String out;
  int reads = 0;
  final kills = <String>[];
  _PsShell(this.out);

  @override
  Future<String> readOutput(String command) async {
    reads++;
    return out;
  }

  @override
  Future<ProcessRunResult> executeSync(String command) async {
    kills.add(command);
    return const ProcessRunResult(exitCode: 0, stdout: '', stderr: '');
  }

  @override
  void dispose() {}

  @override
  noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Mounts extends StorageController {
  _Mounts() {
    state = AsyncValue.data([
      MountPoint.fromDfLine('/dev/nvme0n1p2 ext4 1.8T 1.1T 650G 63% /'),
      MountPoint.fromDfLine('/dev/nvme1n1p1 ext4 3.6T 3.3T 290G 93% /mnt/dati'),
    ]);
  }

  @override
  Future<void> loadAllMountPoints() async {}
}

class _Dirs extends DirectorySizesController {
  _Dirs() {
    state = AsyncValue.data([
      DirectoryInfo.fromDuLine('412G /home'),
      DirectoryInfo.fromDuLine('64G /usr'),
    ]);
  }

  @override
  Future<void> loadDirectorySizes(String mountPoint) async {}
}

const _ps = '''USER PID %CPU %MEM VSZ RSS TTY STAT START TIME COMMAND
me 2828947 160 0.1 1234 131072 ? Sl 21:06 0:10 /home/me/flutter/bin/cache/artifacts/engine/linux-x64/flutter_tester --enable-checked-mode
me 2828955 100 0.0 1234 3000 ? S 21:06 0:00 bash -c ps aux --sort=-%cpu | head -21
me 2828929 122 9.8 1234 12884901 ? Sl 21:06 0:10 /home/me/ai/llama.cpp/build/bin/llama-server -m qwen.gguf
''';

final _metrics = SystemMetrics(
  cpuUsage: 37,
  memoryUsage: 42.6,
  diskUsage: 63,
  totalMemoryMB: 124115,
  usedMemoryMB: 52900,
  freeMemoryMB: 71215,
  unusedMemoryMB: 17578,
  totalDiskGB: 1800,
  usedDiskGB: 1100,
  freeDiskGB: 650,
  lastUpdate: DateTime.now(),
  loadAverages: const [11.2, 9.8, 7.4],
  swapTotalMB: 8192,
  swapUsedMB: 6592,
  swapUsagePercent: 80.5,
  perCoreUsage: [for (var i = 0; i < 32; i++) i == 7 ? 98.0 : 20.0],
  cpuTempC: 69.8,
  cpuFreqMHz: 4820,
  cpuCores: 32,
  cpuModel: 'AMD Ryzen 9 9950X3D 16-Core Processor',
);

void main() {
  late _PsShell shell;

  setUp(() => shell = _PsShell(_ps));

  Future<void> pump(
    WidgetTester tester,
    Widget page, {
    SystemMetrics? metrics,
    Size size = const Size(1400, 2000),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          systemMetricsProvider.overrideWith(
            (ref) => SystemMetricsNotifier.withoutPolling(metrics ?? _metrics),
          ),
          gpuMetricsProvider.overrideWith(
            (ref) => GpuMetricsNotifier.withoutPolling(
              GpuMetricsService(drmRoot: '/nonexistent-drm'),
            ),
          ),
          machineHistoryProvider.overrideWith(
            (ref) => MachineHistoryNotifier(
              const MachineHistory(cpu: [20, 30, 37], ram: [42, 43]),
            ),
          ),
          processListProvider.overrideWith(
            (ref, sort) => ProcessController(shell: shell),
          ),
          storageControllerProvider.overrideWith((ref) => _Mounts()),
          directorySizesControllerProvider.overrideWith((ref) => _Dirs()),
          ...machineProbeOverrides(),
        ],
        child: MaterialApp(home: page),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Future<void> unmount(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  group('Processore', () {
    testWidgets('su un Mac, dove il carico di ogni thread non si legge, la '
        'sezione non c\'è', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      try {
        await pump(
          tester,
          const CpuDetailScreen(),
          metrics: SystemMetrics.initial(),
        );
        expect(find.text('Ogni thread'), findsNothing);
        expect(find.textContaining('seconda lettura'), findsNothing);
        await unmount(tester);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('il kernel di prova dice che non ha aggiornamenti di '
        'sicurezza, e le attese si leggono in percentuale', (tester) async {
      await pump(tester, const CpuDetailScreen());

      expect(find.text('Kernel e attese'), findsOneWidget);
      expect(find.text('7.4.0-070400rc6-generic'), findsOneWidget);
      expect(
        find.textContaining('niente aggiornamenti di sicurezza'),
        findsOneWidget,
      );
      expect(find.text('6,2 %'), findsOneWidget);
      expect(find.text('EEVDF'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('il carico adesso, a numero e a parole, prima dei processi', (
      tester,
    ) async {
      await pump(tester, const CpuDetailScreen());

      // Il titolo, e l'intestazione della colonna dei processi.
      expect(find.text('Processore'), findsNWidgets(2));
      // «16-Core Processor» via: i thread li conta il sottotitolo.
      expect(find.text('AMD Ryzen 9 9950X3D · 32 thread'), findsOneWidget);
      expect(find.text('37 %'), findsOneWidget);
      expect(find.text('tranquillo'), findsOneWidget);
      expect(find.text('70 °C'), findsOneWidget);
      expect(find.text('4,82 GHz'), findsOneWidget);
      expect(
        find.textContaining('Il più carico: thread 7 a 98'),
        findsOneWidget,
      );
      await unmount(tester);
    });

    testWidgets('i processi si chiamano col loro programma, il ps della '
        'lista non c\'è, e 160 % di ps sono 1,6 thread', (tester) async {
      await pump(tester, const CpuDetailScreen());

      expect(find.text('flutter_tester'), findsOneWidget);
      expect(find.text('llama-server'), findsOneWidget);
      expect(find.text('bash'), findsNothing);
      expect(find.text('1,6 thread'), findsOneWidget);
      await unmount(tester);
    });

    testWidgets('«Termina» chiede conferma nominando programma e PID, e '
        '«Annulla» non manda niente al kernel', (tester) async {
      await pump(tester, const CpuDetailScreen());

      await tester.tap(findTooltip('Azioni su flutter_tester'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Termina'));
      await tester.pumpAndSettle();
      expect(find.text('Terminare flutter_tester?'), findsOneWidget);
      expect(find.textContaining('PID 2828947'), findsOneWidget);

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(shell.kills, isEmpty);

      await tester.tap(findTooltip('Azioni su flutter_tester'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Termina'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Termina'));
      await tester.pumpAndSettle();
      expect(shell.kills, ['kill -- 2828947']);
      await unmount(tester);
    });

    testWidgets('«Abbassa la priorità» chiede conferma, e solo «Abbassa» '
        'manda renice verso il basso', (tester) async {
      await pump(tester, const CpuDetailScreen());

      await tester.tap(findTooltip('Azioni su flutter_tester'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abbassa la priorità'));
      await tester.pumpAndSettle();
      expect(
        find.text('Abbassare la priorità di flutter_tester?'),
        findsOneWidget,
      );

      await tester.tap(find.text('Annulla'));
      await tester.pumpAndSettle();
      expect(shell.kills, isEmpty);

      await tester.tap(findTooltip('Azioni su flutter_tester'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abbassa la priorità'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Abbassa'));
      await tester.pumpAndSettle();
      expect(shell.kills, ['renice -n 10 -p 2828947']);
      await unmount(tester);
    });

    testWidgets('la lista si aggiorna da sola, e si ferma sotto il '
        'puntatore: le righe non scivolano mentre miri a «Termina»', (
      tester,
    ) async {
      await pump(tester, const CpuDetailScreen());
      final first = shell.reads;

      await tester.pump(const Duration(seconds: 3));
      expect(shell.reads, first + 1);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(
        location: tester.getCenter(find.text('flutter_tester')),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      expect(shell.reads, first + 1, reason: 'fermo mentre ci sei sopra');
      expect(find.text('Fermo mentre ci sei sopra'), findsOneWidget);

      await mouse.moveTo(Offset.zero);
      await tester.pump(const Duration(seconds: 3));
      expect(shell.reads, first + 2);
      await mouse.removePointer();
      await unmount(tester);
    });

    testWidgets('«Ferma l\'elenco» lo ferma finché non lo riprendi', (
      tester,
    ) async {
      await pump(tester, const CpuDetailScreen());
      final first = shell.reads;

      await tester.tap(findTooltip('Ferma l\'elenco'));
      await tester.pump(const Duration(seconds: 9));
      expect(shell.reads, first);

      await tester.tap(findTooltip('Riprendi l\'elenco'));
      await tester.pump();
      expect(shell.reads, first + 1, reason: 'riprendendo rilegge subito');
      await unmount(tester);
    });

    testWidgets('coperta da un\'altra pagina non lancia ps per nessuno', (
      tester,
    ) async {
      await pump(tester, const CpuDetailScreen());
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(MaterialPageRoute<void>(builder: (_) => const Scaffold()));
      await tester.pumpAndSettle();
      final covered = shell.reads;

      await tester.pump(const Duration(seconds: 9));
      expect(shell.reads, covered);
      await unmount(tester);
    });
  });

  group('Memoria', () {
    testWidgets('la barra dice cosa è dei programmi, cosa è cache e cosa '
        'è libera davvero — «usata» da sola su Linux mente', (tester) async {
      await pump(tester, const RamDetailScreen());

      expect(find.text('Memoria'), findsNWidgets(2));
      expect(find.text('In uso dai programmi'), findsWidgets);
      expect(find.text('Cache, si libera da sola'), findsOneWidget);
      // 71215 disponibili - 17578 libere davvero = 53637 MB di cache.
      expect(find.text('52,4 GB'), findsOneWidget);
      expect(find.text('Swap'), findsOneWidget);
      expect(find.text('llama-server'), findsOneWidget);
      expect(find.text('12,3 GB'), findsOneWidget);
      await unmount(tester);
    });
  });

  group('Disco', () {
    test('il disco di un Mac ha un nome, gli altri il loro percorso', () {
      expect(mountName(italianL10n, '/System/Volumes/Data'), 'Disco del Mac');
      expect(mountName(italianL10n, '/Volumes/USB'), '/Volumes/USB');
      expect(mountName(italianL10n, '/home'), '/home');
    });

    testWidgets('in testa il dispositivo più pieno, in parole e a numero', (
      tester,
    ) async {
      await pump(tester, const DiskDetailScreen());

      expect(find.text('93 %'), findsWidgets);
      expect(find.text('quasi piena'), findsOneWidget);
      expect(find.text('/mnt/dati · 290 GB liberi'), findsOneWidget);
      expect(find.text('/home'), findsOneWidget);
      expect(find.text('412 GB'), findsOneWidget);
      await unmount(tester);
    });
  });

  // Android è la seconda piattaforma: le colonne fisse della tabella da
  // sole superavano i 375 px di un telefono.
  for (final (name, page) in [
    ('Processore', const CpuDetailScreen()),
    ('Memoria', const RamDetailScreen()),
    ('Disco', const DiskDetailScreen()),
  ]) {
    testWidgets('$name entra in un telefono senza debordare', (tester) async {
      await pump(tester, page, size: const Size(400, 2400));
      expect(tester.takeException(), isNull);
      await unmount(tester);
    });
  }
}
