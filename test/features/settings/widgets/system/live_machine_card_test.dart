// «Adesso» in Sistema → DIAGNOSTICA: the load of this moment, with the
// words of the machine pages, and a way to each page.
import 'package:brainiac_plus/core/services/gpu_metrics_service.dart';
import 'package:brainiac_plus/features/settings/widgets/system/live_machine_card.dart';
import 'package:brainiac_plus/routes/app_routes.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../support/live_machine_fakes.dart';

Future<List<String>> _pump(
  WidgetTester t,
  List<Override> overrides, {
  double width = 900,
}) async {
  t.view.physicalSize = Size(width, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final pushed = <String>[];
  await t.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(
        onGenerateRoute: (s) {
          pushed.add(s.name!);
          return MaterialPageRoute(builder: (_) => const SizedBox());
        },
        home: const Scaffold(
          body: SingleChildScrollView(child: LiveMachineCard()),
        ),
      ),
    ),
  );
  await t.pump();
  return pushed;
}

/// The machine pages write a thin no-break space before % and GB.
String _n(String s) =>
    s.replaceAll(' %', '\u202f%').replaceAll(' GB', '\u202fGB');

void main() {
  testWidgets('before the first reading it says so, not «0 %»', (t) async {
    await _pump(t, liveMachineFakes());

    expect(find.text('Adesso'), findsOneWidget);
    expect(find.text('dal vivo'), findsOneWidget);
    expect(find.text(_n('0 %')), findsNothing);
    expect(find.text('Lettura…'), findsNWidgets(2));
    // No GPU read: only processor and memory.
    expect(find.text('Scheda grafica'), findsNothing);
  });

  testWidgets('processor, memory, GPU and VRAM, each said in words too', (
    t,
  ) async {
    await _pump(
      t,
      liveMachineFakes(metrics: liveMachineReading(), gpu: liveGpuReading),
    );

    expect(find.text('Processore'), findsOneWidget);
    expect(find.text(_n('23 %')), findsOneWidget);
    expect(find.text('tranquillo · 54 °C'), findsOneWidget);
    expect(find.text('Memoria'), findsOneWidget);
    expect(find.text(_n('35 %')), findsOneWidget);
    expect(find.text(_n('42,0 GB di 121 GB')), findsOneWidget);
    expect(find.text('Scheda grafica'), findsOneWidget);
    expect(find.text(_n('62 %')), findsOneWidget);
    expect(find.text('impegnato · 61 °C'), findsOneWidget);
    expect(find.text('Memoria per i modelli'), findsOneWidget);
    expect(find.text('VRAM'), findsOneWidget);
    expect(find.text(_n('69 % in uso · libera 10,0 GB')), findsOneWidget);
  });

  group('memoria della GPU per sistema', () {
    const gib = 1024 * 1024 * 1024;
    Future<void> pumpGpu(WidgetTester t, GpuMetrics gpu) =>
        _pump(t, liveMachineFakes(metrics: liveMachineReading(), gpu: gpu));

    testWidgets('discreta: la VRAM, e la condivisa accanto, non sommata', (
      t,
    ) async {
      await pumpGpu(
        t,
        const GpuMetrics(
          cardId: 'card1',
          vramUsedBytes: 22 * gib,
          vramTotalBytes: 32 * gib,
          gttUsedBytes: gib,
          gttTotalBytes: 60 * gib,
        ),
      );
      expect(find.text('VRAM'), findsOneWidget);
      expect(find.text('Veloce'), findsOneWidget);
      expect(find.text(_n('69 % in uso · libera 10,0 GB')), findsOneWidget);
      // The borrowed RAM in its own tile, said slower: never summed.
      expect(find.text('RAM in prestito'), findsOneWidget);
      expect(find.text('Più lenta'), findsOneWidget);
      expect(find.text(_n('1,7 % in uso · libera 59,0 GB')), findsOneWidget);
      // Room in the card: the status says so, with no button.
      expect(
        find.text(
          'Tutto nella memoria veloce: i modelli rispondono alla massima velocità.',
        ),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('gpu.memory.status.action')),
        findsNothing,
      );
      // The RAM the card took, marked on the memory bar.
      expect(
        find.text(_n('42,0 GB di 121 GB · 1,0 GB alla GPU')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('settings.system.live.lent')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('gpu.memory.ruler')), findsOneWidget);
    });

    testWidgets("integrata: la condivisa è la memoria, la VRAM una riserva", (
      t,
    ) async {
      await pumpGpu(
        t,
        const GpuMetrics(
          cardId: 'card0',
          vramUsedBytes: 0,
          vramTotalBytes: 2 * gib,
          gttUsedBytes: 15 * gib,
          gttTotalBytes: 60 * gib,
          memoryKind: GpuMemoryKind.integrated,
        ),
      );
      expect(find.text('RAM del PC'), findsOneWidget);
      expect(find.text('Condivisa'), findsOneWidget);
      expect(find.text(_n('25 % in uso · libera 45,0 GB')), findsOneWidget);
      expect(find.text('GPU integrata: non ha memoria sua'), findsOneWidget);
      expect(find.byKey(const ValueKey('gpu.memory.ruler')), findsNothing);
    });

    testWidgets('Apple Silicon: memoria unificata, niente condivisa', (
      t,
    ) async {
      await pumpGpu(
        t,
        const GpuMetrics(
          cardId: 'apple',
          vramUsedBytes: 12 * gib,
          vramTotalBytes: 48 * gib,
          gttUsedBytes: gib,
          gttTotalBytes: 60 * gib,
          memoryKind: GpuMemoryKind.unified,
        ),
      );
      expect(find.text('Memoria unificata'), findsOneWidget);
      expect(find.text(_n('25 % in uso · libera 36,0 GB')), findsOneWidget);
      // A Mac's GPU does not borrow: nothing marked on the RAM bar.
      expect(
        find.byKey(const ValueKey('settings.system.live.lent')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('settings.system.live.shared')),
        findsNothing,
      );
    });
  });

  group('stato della memoria per i modelli', () {
    const gib = 1024 * 1024 * 1024;
    testWidgets('in prestito: arancio, a parole, e porta al Motore', (t) async {
      final pushed = await _pump(
        t,
        liveMachineFakes(
          metrics: liveMachineReading(),
          gpu: const GpuMetrics(
            cardId: 'card1',
            vramUsedBytes: 31 * gib,
            vramTotalBytes: 32 * gib,
            gttUsedBytes: 6 * gib,
            gttTotalBytes: 60 * gib,
          ),
        ),
      );
      expect(
        find.text(
          _n(
            '6,0 GB in prestito dalla RAM: il modello risponde molto più piano.',
          ),
        ),
        findsOneWidget,
      );
      await t.tap(find.text('Scegli un altro modello'));
      await t.pumpAndSettle();
      expect(pushed.last, AppRoutes.settingsAI);
    });

    testWidgets('piena: rosso, a parole, e «Apri il Motore»', (t) async {
      await _pump(
        t,
        liveMachineFakes(
          metrics: liveMachineReading(),
          gpu: const GpuMetrics(
            cardId: 'card1',
            vramUsedBytes: 32 * gib,
            vramTotalBytes: 32 * gib,
            gttUsedBytes: 55 * gib,
            gttTotalBytes: 60 * gib,
          ),
        ),
      );
      expect(
        find.text(
          'Memoria finita: un modello più grande non parte, o va molto piano.',
        ),
        findsOneWidget,
      );
      expect(find.text('Apri il Motore'), findsOneWidget);
    });
  });

  testWidgets(
    'GPU panel beside processor and memory when wide, below when narrow',
    (t) async {
      final fakes = liveMachineFakes(
        metrics: liveMachineReading(),
        gpu: liveGpuReading,
      );
      double top(String key) => t.getTopLeft(find.byKey(ValueKey(key))).dy;

      double left(String key) => t.getTopLeft(find.byKey(ValueKey(key))).dx;

      await _pump(t, fakes);
      expect(
        top('settings.system.live.gpu'),
        closeTo(top('settings.system.live.cpu'), 2),
      );
      expect(
        left('settings.system.live.gpu'),
        greaterThan(left('settings.system.live.cpu')),
      );
      expect(
        top('settings.system.live.memory'),
        greaterThan(top('settings.system.live.cpu')),
      );

      await _pump(t, fakes, width: 420);
      expect(
        top('settings.system.live.memory'),
        top('settings.system.live.cpu'),
      );
      expect(
        top('settings.system.live.gpu'),
        greaterThan(top('settings.system.live.cpu')),
      );
    },
  );

  testWidgets('a full memory is red and says it, not by colour alone', (
    t,
  ) async {
    await _pump(
      t,
      liveMachineFakes(metrics: liveMachineReading(usedMB: 115 * 1024)),
    );
    expect(find.text(_n('95 %')), findsOneWidget);
    expect(
      find.bySemanticsLabel(_n('Memoria: 95 %, 115 GB di 121 GB')),
      findsOneWidget,
    );
  });

  testWidgets('each gauge opens its page', (t) async {
    final pushed = await _pump(
      t,
      liveMachineFakes(metrics: liveMachineReading(), gpu: liveGpuReading),
    );
    for (final key in ['cpu', 'memory', 'gpu', 'vram']) {
      await t.tap(find.byKey(ValueKey('settings.system.live.$key')));
      await t.pumpAndSettle();
      t.state<NavigatorState>(find.byType(Navigator)).pop();
      await t.pumpAndSettle();
    }
    expect(pushed, [
      AppRoutes.cpuDetail,
      AppRoutes.ramDetail,
      AppRoutes.gpuDetail,
      AppRoutes.gpuDetail,
    ]);
  });

  testWidgets('the background agents, and the way to their runs', (t) async {
    var pushed = await _pump(t, liveMachineFakes());
    expect(find.text('Nessun agente in background'), findsOneWidget);

    pushed = await _pump(t, liveMachineFakes(load: (running: 1, queued: 2)));
    expect(
      find.text('Agenti in background: 1 al lavoro, 2 in coda'),
      findsOneWidget,
    );
    await t.tap(find.text('Esecuzioni'));
    await t.pump();
    expect(pushed, [AppRoutes.agentRuns]);
  });
}
