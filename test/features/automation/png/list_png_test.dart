// Le PNG della lista delle automazioni (unità B2): i quattro gruppi con righe
// di ogni tipo alle tre misure, la lista vuota, la conferma di eliminazione,
// una riga appena creata che si illumina, la legenda dei tasti (col suo
// gemello senza fuoco: la sezione dopo la lista sta allo stesso posto) e una
// riga che lavora nella sandbox perché la sua cartella non c'è più.
//
//   AUTOMATIONS_PNG=<cartella> flutter test --no-pub \
//     test/features/automation/png/list_png_test.dart
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_list.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../automation_png.dart';
import '../automation_test_harness.dart';

void main() {
  setUpAll(loadDashboardPngFonts);

  late AutomationTestBench bench;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    bench = await AutomationTestBench.open();
  });
  tearDown(() => bench.close());

  final skip = automationPngDir == null;

  for (final size in automationPngSizes) {
    testWidgets('i quattro gruppi a ${size.width.toInt()}', (tester) async {
      await _seedVaried(bench);
      await _draw(
        tester,
        bench: bench,
        name: 'list',
        size: size,
        home: const _Page(),
        prepare: (tester) async => bench.queue.put(_tasks),
      );
    }, skip: skip);
  }

  // Ogni «Da sistemare» col suo passo: la pianificazione che non si capisce
  // e quella che non scatta mai («Correggi «Quando»»), l'istruzione che
  // manca, un'esecuzione fallita. Largo e stretto, dove il passo va a capo.
  for (final size in [automationPngSizes.first, automationPngSizes.last]) {
    testWidgets('ogni riga da sistemare col suo passo, a '
        '${size.width.toInt()}', (tester) async {
      await bench.seed(
        [
          automation(
            'x1',
            name: 'Quando mi va',
            prompt: 'riordina la cartella dei download',
            cron: 'quando mi va',
          ),
          automation(
            'x2',
            name: 'Il 30 febbraio',
            prompt: 'fai il backup delle foto',
            cron: '0 0 30 2 *',
          ),
          automation(
            'd1',
            name: 'Pulizia dei download',
            prompt: null,
            cron: '0 9 * * 1',
          ),
          automation(
            'f1',
            name: 'Guardia dello spazio su disco',
            prompt: 'controlla lo spazio libero e dimmi cosa lo occupa',
            cron: '0 20 * * *',
          ),
        ],
        logs: [
          _log(
            'f1',
            DateTime(2026, 11, 3, 3),
            error: 'Il disco /mnt/backup non risponde',
          ),
        ],
      );
      await _draw(
        tester,
        bench: bench,
        name: 'list-steps',
        size: size,
        home: const _Page(),
      );
    }, skip: skip);
  }

  testWidgets('la lista vuota', (tester) async {
    await _draw(
      tester,
      bench: bench,
      name: 'list-empty',
      size: automationPngSizes.first,
      home: const _Page(),
    );
  }, skip: skip);

  testWidgets('la conferma di eliminazione', (tester) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-delete',
      size: automationPngSizes[1],
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(find.byKey(const ValueKey('auto.row.menu.delete')));
        await tester.pump();
      },
    );
  }, skip: skip);

  testWidgets('la riga appena creata si illumina', (tester) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-highlight',
      size: automationPngSizes.first,
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        ProviderScope.containerOf(
          tester.element(find.byType(AutomationList)),
        ).read(automationHighlightProvider.notifier).state = 'm1';
        await tester.pump();
      },
    );
  }, skip: skip);

  testWidgets('il fuoco da tastiera su una riga, con la legenda dei tasti', (
    tester,
  ) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-focus',
      size: automationPngSizes[1],
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        // All'ultima riga: la legenda sta sotto di lei, in fondo alla
        // lista, e la pagina scorre fino in fondo per mostrarla.
        await tester.sendKeyEvent(LogicalKeyboardKey.end);
        await tester.pump();
        final page = Scrollable.of(
          tester.element(find.byKey(const ValueKey('auto.list.keys'))),
        ).position;
        page.jumpTo(page.maxScrollExtent);
        await tester.pump();
      },
    );
  }, skip: skip);

  // Il gemello di list-focus, senza fuoco: la pagina scorsa fino in fondo
  // allo stesso modo. «Parti da un modello» deve stare alla stessa altezza
  // nelle due: la legenda ha il suo posto anche quando non si vede.
  testWidgets('in fondo alla lista, senza fuoco da tastiera', (tester) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-end',
      size: automationPngSizes[1],
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        final page = Scrollable.of(
          tester.element(find.byType(AutomationList)),
        ).position;
        page.jumpTo(page.maxScrollExtent);
        await tester.pump();
      },
    );
  }, skip: skip);

  // Una cartella salvata che non c'è più: l'agente lavora nella sandbox, e
  // la riga lo dice sotto la pianificazione. Accanto, una con la cartella al
  // suo posto e una senza progetto, che non dicono niente in più.
  testWidgets('una riga che lavora nella sandbox', (tester) async {
    await bench.seed(
      [
        automation(
          'g1',
          name: 'Test di rete7',
          prompt: 'guarda i test di rete7 e dimmi quali sono rossi',
          cron: '0 7 * * *',
          projectPath: '$kMissingFolderRoot/rete7',
        ),
        automation(
          'k1',
          name: 'Controllo mattutino',
          prompt: 'guarda i progetti e dimmi quali hanno test rossi',
          projectPath: '/home/progetti/brainiac',
        ),
        automation(
          'm1',
          name: 'Rapporto settimanale',
          prompt: 'scrivi un rapporto di quello che ho fatto questa settimana',
          cron: null,
        ),
      ],
      logs: [_log('g1', DateTime(2026, 11, 3, 5), taskId: 'bgtask:1')],
    );
    await _draw(
      tester,
      bench: bench,
      name: 'list-sandbox',
      size: automationPngSizes.first,
      home: const _Page(),
      prepare: (tester) async => bench.queue.put([
        BackgroundTask(
          id: 'bgtask:1',
          prompt: 'x',
          projectPath: null,
          planMode: false,
          status: TaskStatus.completed,
          createdAt: AutomationTestBench.now,
          startedAt: AutomationTestBench.now,
        ),
      ]),
    );
  }, skip: skip);

  testWidgets('il database che non si legge', (tester) async {
    await bench.db.close();
    await _draw(
      tester,
      bench: bench,
      name: 'list-error',
      size: automationPngSizes.last,
      home: const _Page(),
    );
  }, skip: skip);

  testWidgets('il database che non si legge, coi dettagli tecnici aperti', (
    tester,
  ) async {
    await bench.db.close();
    await _draw(
      tester,
      bench: bench,
      name: 'list-error-details',
      size: automationPngSizes[1],
      home: const _Page(),
      prepare: (tester) async {
        await tester.tap(find.byKey(const ValueKey('auto.list.error.details')));
        await tester.pump();
      },
    );
  }, skip: skip);

  testWidgets('messa in pausa col puntatore sopra: resta al suo posto', (
    tester,
  ) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-hover-paused',
      size: automationPngSizes.first,
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        final at = tester.getCenter(
          find.byKey(const ValueKey('auto.row.a1.switch')),
        );
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: at);
        addTearDown(mouse.removePointer);
        await tester.pump();
        await mouse.down(at);
        await mouse.up();
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }
        // Il toast copre il fondo: qui si guarda la riga.
        ScaffoldMessenger.of(
          tester.element(find.byType(AutomationList)),
        ).removeCurrentSnackBar();
      },
    );
  }, skip: skip);

  // Ogni pausa dice quello che farebbe riattivarla: una pianificata «non
  // parte da sola finché non la riattivi», una a mano «la avvii solo tu»,
  // una rotta «non partirà» e perché. Largo e stretto, dove le frasi più
  // lunghe vanno a capo.
  for (final size in [automationPngSizes.first, automationPngSizes.last]) {
    testWidgets('ogni pausa col suo seguito, a ${size.width.toInt()}', (
      tester,
    ) async {
      await bench.seed([
        automation(
          'p1',
          name: 'Controllo dipendenze',
          prompt: 'controlla se ci sono aggiornamenti delle dipendenze',
          cron: '0 7 * * 1-5',
          active: false,
        ),
        automation(
          'p2',
          name: 'Rapporto settimanale',
          prompt: 'scrivi un rapporto di quello che ho fatto questa settimana',
          cron: null,
          active: false,
        ),
        automation(
          'p3',
          name: 'Pulizia dei download',
          prompt: null,
          cron: '0 9 * * 1',
          active: false,
        ),
        automation(
          'p4',
          name: 'Il 30 febbraio',
          prompt: 'fai il backup delle foto',
          cron: '0 0 30 2 *',
          active: false,
        ),
      ]);
      await _draw(
        tester,
        bench: bench,
        name: 'list-paused-kinds',
        size: size,
        home: const _Page(),
      );
    }, skip: skip);
  }

  testWidgets('il testo ingrandito due volte', (tester) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-text2x',
      size: automationPngSizes[1],
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: const _Page(),
        ),
      ),
      prepare: (tester) async => bench.queue.put(_tasks),
    );
  }, skip: skip);

  testWidgets('il menu ⋯ aperto', (tester) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-menu',
      size: automationPngSizes.first,
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('auto.row.a1.menu')));
        await tester.pump();
      },
    );
  }, skip: skip);

  // Una pianificata in pausa: «Riattiva» porta il calendario del suo modo di
  // partire, non il ⏵ di «Solo a mano» sotto ▷ «Esegui ora».
  testWidgets('il menu ⋯ di una pianificata in pausa', (tester) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-menu-paused',
      size: automationPngSizes.first,
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('auto.row.p1.menu')));
        await tester.pump();
      },
    );
  }, skip: skip);

  // Aperto dalla tastiera (Maiusc+F10): il fuoco sulla prima voce accesa,
  // con l'anello dell'area.
  testWidgets('il menu ⋯ aperto dalla tastiera', (tester) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-menu-keys',
      size: automationPngSizes[1],
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.f10);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }
      },
    );
  }, skip: skip);

  // Col testo al doppio il menu cresce con lui: Material lo fermava a 280
  // px, e «Esegui ora» andava a capo lettera per lettera. Il testo grande è
  // quello del sistema: il menu si apre sopra la pagina, fuori da ogni
  // MediaQuery che la pagina si mette intorno.
  testWidgets('il menu ⋯ aperto dalla tastiera, col testo al doppio', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-menu-keys-x2',
      size: automationPngSizes[1],
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.f10);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
        for (var i = 0; i < 4; i++) {
          await tester.pump();
        }
      },
    );
  }, skip: skip);

  testWidgets('il menu ⋯ di una in pausa, stretta e col testo a 1,5×', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-menu-paused-x15',
      size: automationPngSizes.last,
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        final menu = find.byKey(const ValueKey('auto.row.p1.menu'));
        await tester.ensureVisible(menu);
        await tester.pump();
        await tester.tap(menu);
        await tester.pump();
      },
    );
  }, skip: skip);

  testWidgets('il menu ⋯ di una senza istruzione: «Esegui ora» spenta, glifo '
      'e parole al 60 %', (tester) async {
    await _seedVaried(bench);
    await _draw(
      tester,
      bench: bench,
      name: 'list-menu-off',
      size: automationPngSizes.first,
      home: const _Page(),
      prepare: (tester) async {
        bench.queue.put(_tasks);
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('auto.row.d1.menu')));
        await tester.pump();
      },
    );
  }, skip: skip);
}

/// [drawAutomationPng] con le ombre vere: il banco di prova le sostituisce
/// con un filo nero (`debugDisableShadows`), e il menu e il dialogo
/// sembravano cerchiati a pennarello.
Future<void> _draw(
  WidgetTester tester, {
  required AutomationTestBench bench,
  required String name,
  required Size size,
  required Widget home,
  Future<void> Function(WidgetTester tester)? prepare,
}) async {
  debugDisableShadows = false;
  try {
    await drawAutomationPng(
      tester,
      bench: bench,
      name: name,
      size: size,
      home: home,
      prepare: prepare,
    );
  } finally {
    debugDisableShadows = true;
  }
}

/// Il telaio della pagina (lo costruisce B1): la notte, la colonna da 1080
/// e il titolo della sezione, per giudicare la lista dove starà.
class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Scaffold(
      backgroundColor: HudTheme.background,
      body: SingleChildScrollView(
        padding: EdgeInsets.symmetric(horizontal: narrow ? 16 : 24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1080),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const SizedBox(height: 28),
                Text(
                  'Le tue automazioni',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
                const SizedBox(height: 10),
                Divider(
                  height: 1,
                  thickness: 1,
                  color: Colors.white.withValues(alpha: 0.07),
                ),
                const SizedBox(height: 14),
                const AutomationList(),
                // La sezione dopo, come nella pagina: dove comincia dice se
                // la lista sopra si è allungata.
                const SizedBox(height: 28),
                Text(
                  'Parti da un modello',
                  key: const ValueKey('auto.png.next'),
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: Colors.white.withValues(alpha: 0.92),
                  ),
                ),
                const SizedBox(height: 10),
                Divider(
                  height: 1,
                  thickness: 1,
                  color: Colors.white.withValues(alpha: 0.07),
                ),
                const SizedBox(height: 40),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

AutomationLog _log(String id, DateTime at, {String? taskId, String? error}) =>
    AutomationLog(
      id: '$id-${at.millisecondsSinceEpoch}',
      automationId: id,
      executionMode: AutomationMode.hybrid,
      status: taskId == null
          ? AutomationStatus.failed
          : AutomationStatus.completed,
      startTime: at,
      endTime: at,
      errorMessage: taskId == null ? error : null,
      result: taskId == null ? null : {'agentTaskId': taskId},
    );

Future<void> _seedVaried(AutomationTestBench bench) => bench.seed(
  [
    automation(
      'f1',
      name: 'Riepilogo serale',
      prompt: 'riassumi cosa è cambiato oggi nei miei progetti',
      cron: '0 20 * * *',
    ),
    automation(
      'd1',
      name: 'Pulizia dei download',
      prompt: null,
      cron: '0 9 * * 1',
    ),
    automation(
      'a1',
      name: 'Controllo mattutino',
      prompt: 'guarda i progetti e dimmi quali hanno test rossi',
      cron: '0 8 * * *',
    ),
    automation(
      'a2',
      name: 'Backup dei progetti',
      prompt:
          'fai un archivio delle cartelle dei progetti in ~/Backup, senza '
          'cancellare niente',
      cron: '0 */2 * * *',
    ),
    automation(
      'm1',
      name: 'Rapporto settimanale',
      prompt: 'scrivi un rapporto di quello che ho fatto questa settimana',
      cron: null,
    ),
    automation(
      'p1',
      name: 'Controllo dipendenze',
      prompt: 'controlla se ci sono aggiornamenti delle dipendenze',
      cron: '0 7 * * 1-5',
      active: false,
    ),
  ],
  logs: [
    _log(
      'f1',
      DateTime(2026, 11, 3, 3, 35),
      error: 'Connection refused (127.0.0.1:8081)',
    ),
    _log('a1', DateTime(2026, 11, 3, 5), taskId: 'bgtask:1'),
    _log('a2', DateTime(2026, 11, 3, 6, 58), taskId: 'bgtask:2'),
    _log('m1', DateTime(2026, 11, 3, 6, 55), taskId: 'bgtask:3'),
    _log('p1', DateTime(2026, 11, 2, 7), taskId: 'bgtask:4'),
  ],
);

final _tasks = [
  for (final (id, status) in [
    ('bgtask:1', TaskStatus.completed),
    ('bgtask:2', TaskStatus.queued),
    ('bgtask:4', TaskStatus.completed),
  ])
    BackgroundTask(
      id: id,
      prompt: 'x',
      projectPath: null,
      planMode: false,
      status: status,
      createdAt: AutomationTestBench.now,
      startedAt: status == TaskStatus.queued ? null : AutomationTestBench.now,
    ),
];
