// Le PNG dello storico: un'esecuzione per ogni esito che conta, una da
// rifare perché il motore era giù, lo storico vuoto e quello che non si
// legge, alle tre misure; quello di un'automazione rimasta senza
// istruzione; uno storico lungo, visto dal fondo, e lo stesso aperto dalla
// tastiera e sceso col Tab; e il toast che porta allo storico, col suo
// pulsante a riposo e col fuoco.
//
//   AUTOMATIONS_PNG=<cartella> flutter test --no-pub \
//     test/features/automation/png/history_png_test.dart
import 'dart:async';

import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_feedback.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_runs_sheet.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseException;

import '../automation_png.dart';
import '../automation_test_harness.dart';

/// La memoria degli agenti senza file: le esecuzioni [recorded], ognuna con
/// le proprietà che la coda vi scrive ([props], per id).
class _Memory extends KnowledgeGraphController {
  _Memory(
    List<String> recorded, {
    Map<String, Map<String, String>> props = const {},
  }) : super() {
    final graph = KnowledgeGraph();
    for (final id in {...recorded, ...props.keys}) {
      graph.upsertNode(
        GraphNode(
          id: id,
          type: NodeType.task,
          label: id,
          props: props[id] ?? const {},
        ),
      );
    }
    state = graph;
  }
}

/// L'errore di sqflite quando un altro processo tiene il database.
class _Busy extends DatabaseException {
  _Busy() : super('database is locked (code 5 SQLITE_BUSY)');

  @override
  int? getResultCode() => 5;

  @override
  Object? get result => null;
}

/// Un database che non risponde, come quando un altro processo lo tiene.
class _LockedReads extends AutomationController {
  _LockedReads() : super(AutomationEngine());

  @override
  Future<List<AutomationLog>> logsFor(
    String automationId, {
    int limit = 20,
  }) async => throw _Busy();
}

/// Un database che la prima volta non risponde, e la seconda non ha ancora
/// risposto: «Riprova» sta rileggendo.
class _LockedThenWaiting extends AutomationController {
  _LockedThenWaiting() : super(AutomationEngine());

  int _reads = 0;

  @override
  Future<List<AutomationLog>> logsFor(String automationId, {int limit = 20}) {
    if (_reads++ == 0) return Future.error(_Busy());
    return Completer<List<AutomationLog>>().future;
  }
}

/// La pagina sotto il foglio: solo la notte dell'app, perché la MaterialApp
/// delle PNG non ha sfondo.
class _Host extends ConsumerWidget {
  const _Host();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Il controller legge il database prima che il foglio si apra.
    ref.watch(automationControllerProvider);
    return const Scaffold(backgroundColor: HudTheme.background);
  }
}

const _instruction = 'guarda i progetti e dimmi quali hanno test rossi';

AutomationLog _run(
  String id, {
  required DateTime at,
  String? taskId,
  String? prompt,
  String? error,
}) => AutomationLog(
  id: id,
  automationId: 'a1',
  executionMode: AutomationMode.hybrid,
  status: error == null ? AutomationStatus.completed : AutomationStatus.failed,
  startTime: at,
  endTime: at.add(const Duration(milliseconds: 40)),
  errorMessage: error,
  result: taskId == null ? null : {'agentTaskId': taskId, 'prompt': ?prompt},
);

BackgroundTask _task(
  String id,
  TaskStatus status, {
  DateTime? started,
  DateTime? finished,
  String? error,
  String? summary,
  int steps = 0,
}) => BackgroundTask(
  id: id,
  prompt: _instruction,
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: started ?? DateTime(2026, 11, 3, 5, 30),
  startedAt: started,
  finishedAt: finished,
  error: error,
  summary: summary,
  stepCount: steps,
);

const _report =
    'Agent Pipeline Report — 1 blocker(s)\n'
    '• Dangerous operation requested: "rm -rf build/"';

/// Un mattino vario: in corso adesso, fallita senza istruzione (che manca
/// ancora: «Correggi»), bloccata dal controllo, completata con la sua
/// risposta, e una consegnata che né la coda né la memoria tengono più.
final _morning = [
  _run(
    'a1-0640',
    at: DateTime(2026, 11, 3, 6, 40),
    taskId: 'bgtask:6',
    prompt: _instruction,
  ),
  _run(
    'a1-0600',
    at: DateTime(2026, 11, 3, 6),
    error:
        'Nessun esecutore API per Facebook. Dai a questa automazione un '
        'campo config["prompt"] e la eseguirà l\'agente.',
  ),
  _run(
    'a1-0530',
    at: DateTime(2026, 11, 3, 5, 30),
    taskId: 'bgtask:5',
    prompt: 'svuota build/ e rifai i test',
    error: 'Bloccata dal controllo di sicurezza: $_report',
  ),
  _run(
    'a1-0400',
    at: DateTime(2026, 11, 3, 4),
    taskId: 'bgtask:4',
    prompt: _instruction,
  ),
  _run(
    'a1-0300',
    at: DateTime(2026, 11, 3, 3),
    taskId: 'bgtask:3',
    prompt: _instruction,
  ),
];

final _tasks = [
  _task(
    'bgtask:6',
    TaskStatus.running,
    started: DateTime(2026, 11, 3, 6, 41),
    steps: 4,
  ),
  _task('bgtask:5', TaskStatus.failed, error: _report),
  _task(
    'bgtask:4',
    TaskStatus.completed,
    started: DateTime(2026, 11, 3, 4, 0, 5),
    finished: DateTime(2026, 11, 3, 4, 1, 45),
    summary:
        '## Test rossi\n\n- **rete7**: 3 test rossi in `test/levels/`\n'
        '- **brainiac_plus**: 1 in `test/automation/`\n\n'
        'Gli altri due progetti sono verdi.',
  ),
];

/// Gli altri esiti: ferma a chiedere, fallita perché il motore era giù
/// (la coda non la tiene più, la memoria sì), interrotta dalla chiusura
/// dell'app, annullata durante, completata che si legge dalla memoria, e
/// annullata prima di partire.
final _evening = [
  _run('a1-0630', at: DateTime(2026, 11, 3, 6, 30), taskId: 'bgtask:16'),
  _run('a1-0600', at: DateTime(2026, 11, 3, 6), taskId: 'bgtask:15'),
  _run('a1-0500', at: DateTime(2026, 11, 3, 5), taskId: 'bgtask:14'),
  _run('a1-0400', at: DateTime(2026, 11, 3, 4), taskId: 'bgtask:13'),
  _run('a1-0300', at: DateTime(2026, 11, 3, 3), taskId: 'bgtask:12'),
  _run('a1-0200', at: DateTime(2026, 11, 3, 2), taskId: 'bgtask:11'),
];

final _eveningTasks = [
  _task(
    'bgtask:16',
    TaskStatus.needsInput,
    started: DateTime(2026, 11, 3, 6, 30, 4),
    finished: DateTime(2026, 11, 3, 6, 44),
    summary:
        'Posso cancellare la cartella `build/` di rete7? Contiene 2,1 GB di '
        'artefatti vecchi.',
  ),
  _task(
    'bgtask:14',
    TaskStatus.interrupted,
    started: DateTime(2026, 11, 3, 5, 0, 3),
  ),
  _task(
    'bgtask:13',
    TaskStatus.cancelled,
    started: DateTime(2026, 11, 3, 4, 0, 2),
    finished: DateTime(2026, 11, 3, 4, 3, 14),
  ),
  _task(
    'bgtask:11',
    TaskStatus.cancelled,
    finished: DateTime(2026, 11, 3, 2, 1),
  ),
];

/// Quello che la memoria degli agenti tiene dei compiti usciti dalla coda.
const _eveningMemory = {
  'bgtask:15': {
    'outcome': 'failed',
    'durationMs': '12000',
    'steps': '0',
    'summary': 'Local LLM server not available — start Ollama/DS4 and retry.',
    'verdict': 'failed',
    'stopCode': 'backendUnavailable',
  },
  'bgtask:12': {
    'outcome': 'completed',
    'durationMs': '94000',
    'steps': '5',
    'summary': 'Tutti e quattro i progetti sono verdi.',
    'verdict': 'passed',
    'stopCode': 'done',
  },
};

/// L'ultima è fallita perché il motore era giù: «Esegui ora» la rifà da
/// qui. Sotto, le sere prima: ieri completata, domenica il motore giù anche
/// lei (ma non è l'ultima: niente «Esegui ora»), sabato completata. Le
/// intestazioni di tutti i giorni: «Oggi», «Ieri», e quelle con la data.
const _engineDown = 'Connection refused (127.0.0.1:8081)';

const _summaryInstruction = 'riassumi cosa è cambiato oggi nei progetti';

final _retry = [
  _run('a1-r0', at: DateTime(2026, 11, 3, 6, 40), error: _engineDown),
  _run(
    'a1-r1',
    at: DateTime(2026, 11, 2, 20),
    taskId: 'bgtask:r1',
    prompt: _summaryInstruction,
  ),
  _run('a1-r2', at: DateTime(2026, 11, 1, 20), error: _engineDown),
  _run(
    'a1-r3',
    at: DateTime(2026, 10, 31, 20),
    taskId: 'bgtask:r3',
    prompt: _summaryInstruction,
  ),
];

const _retryMemory = {
  'bgtask:r1': {
    'outcome': 'completed',
    'durationMs': '86000',
    'steps': '5',
    'summary': 'Due progetti cambiati: rete7 (3 commit) e brainiac_plus (1).',
    'verdict': 'passed',
    'stopCode': 'done',
  },
  'bgtask:r3': {
    'outcome': 'completed',
    'durationMs': '71000',
    'steps': '4',
    'summary': 'Niente di nuovo nei progetti.',
    'verdict': 'passed',
    'stopCode': 'done',
  },
};

/// Due mattine andate bene alle 08:00, ieri e l'altro ieri; poi l'istruzione
/// è stata svuotata, e l'automazione non partirà più.
final _emptied = [
  _run(
    'a1-e2',
    at: DateTime(2026, 11, 2, 8),
    taskId: 'bgtask:e2',
    prompt: _instruction,
  ),
  _run(
    'a1-e1',
    at: DateTime(2026, 11, 1, 8),
    taskId: 'bgtask:e1',
    prompt: _instruction,
  ),
];

const _emptiedMemory = {
  'bgtask:e2': {
    'outcome': 'completed',
    'durationMs': '78000',
    'steps': '5',
    'summary': 'Nessun test rosso.',
    'verdict': 'passed',
    'stopCode': 'done',
  },
  'bgtask:e1': {
    'outcome': 'completed',
    'durationMs': '91000',
    'steps': '6',
    'summary': 'rete7 ha 1 test rosso in `test/levels/`.',
    'verdict': 'passed',
    'stopCode': 'done',
  },
};

/// Un'automazione oraria in una giornata lunga: ventidue esecuzioni, da
/// ieri sera alle 20:00 a oggi alle 17:00, le ultime tre ancora nella coda,
/// le altre nella memoria, a parte le più vecchie, che nessuno tiene più.
/// Lo storico ne mostra venti, e dal fondo si vede il passaggio da oggi a
/// ieri: sono le 17:30 del 2 novembre.
final _hourlyStart = DateTime(2026, 11, 1, 20);
final _hourlyNow = DateTime(2026, 11, 2, 17, 30);

List<AutomationLog> get _hourly => [
  for (var h = 0; h < 22; h++)
    _run(
      'a1-h$h',
      at: _hourlyStart.add(Duration(hours: h)),
      taskId: 'bgtask:h$h',
      prompt: _instruction,
    ),
];

Map<String, Map<String, String>> get _hourlyMemory => {
  for (var h = 4; h < 19; h++)
    'bgtask:h$h': h % 6 == 4
        ? {
            'outcome': 'failed',
            'durationMs': '${30000 + h * 1000}',
            'steps': '3',
            'summary':
                'Il ragionamento ha esaurito i token prima di rispondere.',
            'verdict': 'failed',
            'stopCode': 'transportError',
          }
        : {
            'outcome': 'completed',
            'durationMs': '${60000 + h * 7000}',
            'steps': '6',
            'summary': h.isEven
                ? 'Nessun test rosso.'
                : 'rete7 ha 1 test rosso in `test/levels/`.',
            'verdict': 'passed',
            'stopCode': 'done',
          },
};

List<BackgroundTask> get _hourlyTasks => [
  for (var h = 19; h < 22; h++)
    _task(
      'bgtask:h$h',
      TaskStatus.completed,
      started: _hourlyStart.add(Duration(hours: h, seconds: 4)),
      finished: _hourlyStart.add(Duration(hours: h, minutes: 1, seconds: 20)),
      summary: 'Nessun test rosso.',
    ),
];

void main() {
  late AutomationTestBench bench;

  setUpAll(loadDashboardPngFonts);
  setUp(() async => bench = await AutomationTestBench.open());
  tearDown(() => bench.close());

  /// Apre lo storico di [target] sopra la pagina, con [tasks] in coda, come
  /// da un clic o, con [byKeyboard], dalla tastiera; poi [after], con il
  /// foglio già aperto.
  Future<void> Function(WidgetTester) opening(
    Automation target, {
    List<BackgroundTask> tasks = const [],
    bool byKeyboard = false,
    Future<void> Function(WidgetTester tester)? after,
  }) => (tester) async {
    final host = tester.element(find.byType(_Host));
    if (tasks.isNotEmpty) {
      ProviderScope.containerOf(host).read(backgroundAgentQueueProvider);
      bench.queue.put(tasks);
    }
    unawaited(showAutomationHistory(host, target, byKeyboard: byKeyboard));
    if (after != null) {
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 400));
      await after(tester);
    }
  };

  for (final size in automationPngSizes) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('storico vario $label', (tester) async {
      // L'istruzione manca adesso: la fallita delle 06:00 offre «Correggi».
      final a = automation('a1', prompt: null);
      await bench.seed([a], logs: _morning);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'history',
        size: size,
        home: const _Host(),
        extra: [
          knowledgeGraphProvider.overrideWith((ref) => _Memory(['bgtask:4'])),
        ],
        prepare: opening(a, tasks: _tasks),
      );
    }, skip: automationPngDir == null);

    testWidgets('storico, gli altri esiti $label', (tester) async {
      final a = automation('a1');
      await bench.seed([a], logs: _evening);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'history-other',
        size: size,
        home: const _Host(),
        extra: [
          knowledgeGraphProvider.overrideWith(
            (ref) => _Memory(const [], props: _eveningMemory),
          ),
          // Nella stessa sessione: la coda sa riprendere chi chiede.
          automationTaskResumableProvider.overrideWith((ref, id) => true),
        ],
        prepare: opening(a, tasks: _eveningTasks),
      );
    }, skip: automationPngDir == null);

    testWidgets('storico, l\'ultima da rifare $label', (tester) async {
      final a = automation(
        'a1',
        name: 'Riepilogo serale',
        cron: '0 20 * * *',
        prompt: _summaryInstruction,
      );
      await bench.seed([a], logs: _retry);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'history-retry',
        size: size,
        home: const _Host(),
        extra: [
          knowledgeGraphProvider.overrideWith(
            (ref) => _Memory(const [], props: _retryMemory),
          ),
        ],
        prepare: opening(a),
      );
    }, skip: automationPngDir == null);

    testWidgets('storico vuoto $label', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'history-empty',
        size: size,
        home: const _Host(),
        extra: [
          knowledgeGraphProvider.overrideWith((ref) => _Memory(const [])),
        ],
        prepare: opening(a),
      );
    }, skip: automationPngDir == null);

    testWidgets('storico che non si legge $label', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'history-error',
        size: size,
        home: const _Host(),
        extra: [
          knowledgeGraphProvider.overrideWith((ref) => _Memory(const [])),
          automationControllerProvider.overrideWith((ref) => _LockedReads()),
        ],
        prepare: opening(a),
      );
    }, skip: automationPngDir == null);
  }

  // Il mattino vario col testo al doppio: i glifi degli esiti, la ✕ di
  // «Chiudi», la penna di «Correggi», la freccia di «Dettagli tecnici», il
  // timer e la freccia di ogni riga crescono con le parole accanto.
  testWidgets('storico col testo al doppio 560x900', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final a = automation('a1', prompt: null);
    await bench.seed([a], logs: _morning);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'history-text2x',
      size: const Size(560, 900),
      home: const _Host(),
      extra: [
        knowledgeGraphProvider.overrideWith((ref) => _Memory(['bgtask:4'])),
      ],
      prepare: opening(a, tasks: _tasks),
    );
  }, skip: automationPngDir == null);

  // Mai eseguita ma già al lavoro (partita dalla riga, il suo log non c'è
  // ancora): «Esegui ora» ha l'anello fermo viola delle righe al posto del
  // glifo, non una rotella bianca sua.
  testWidgets('storico vuoto, già al lavoro 1100x760', (tester) async {
    final a = automation('a1');
    await bench.seed([a]);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'history-empty-busy',
      size: const Size(1100, 760),
      home: const _Host(),
      extra: [
        knowledgeGraphProvider.overrideWith((ref) => _Memory(const [])),
        automationBusyProvider.overrideWith((ref, id) => id == 'a1'),
      ],
      prepare: opening(a),
    );
  }, skip: automationPngDir == null);

  // Gli stessi esiti dopo un riavvio: la coda ha ricaricato il compito fermo
  // a chiedere senza il punto da cui ripartire (quella del banco non lo ha
  // mai). La mano neutra, nessun «Rispondi»: non è più viva. Al suo posto
  // «Esegui ora», che la rifà da capo dentro il suo storico.
  testWidgets('storico, ferma a chiedere dopo un riavvio 1100x760', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed([a], logs: _evening);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'history-other-restart',
      size: const Size(1100, 760),
      home: const _Host(),
      extra: [
        knowledgeGraphProvider.overrideWith(
          (ref) => _Memory(const [], props: _eveningMemory),
        ),
      ],
      prepare: opening(a, tasks: _eveningTasks),
    );
  }, skip: automationPngDir == null);

  testWidgets('storico vuoto, senza istruzione 1100x760', (tester) async {
    final a = automation('a1', prompt: null, cron: null);
    await bench.seed([a]);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'history-empty-write',
      size: const Size(1100, 760),
      home: const _Host(),
      extra: [knowledgeGraphProvider.overrideWith((ref) => _Memory(const []))],
      prepare: opening(a),
    );
  }, skip: automationPngDir == null);

  // L'istruzione svuotata dopo due mattine andate bene: la testata dice
  // «non partirà: manca l'istruzione», e «Scrivi cosa deve fare» sta in
  // cima, prima del primo giorno, come nello storico vuoto.
  testWidgets('storico, senza più l\'istruzione 1100x760', (tester) async {
    final a = automation('a1', prompt: '');
    await bench.seed([a], logs: _emptied);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'history-no-instruction',
      size: const Size(1100, 760),
      home: const _Host(),
      extra: [
        knowledgeGraphProvider.overrideWith(
          (ref) => _Memory(const [], props: _emptiedMemory),
        ),
      ],
      prepare: opening(a),
    );
  }, skip: automationPngDir == null);

  // «Riprova» mentre rilegge: resta dov'era, «Riprovo…», con l'anello fermo
  // al posto del glifo. Prima al suo posto compariva «Leggo lo storico…», e
  // il fuoco del pulsante cadeva su «Chiudi».
  testWidgets('storico che non si legge, mentre riprova 1100x760', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed([a]);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'history-error-retrying',
      size: const Size(1100, 760),
      home: const _Host(),
      extra: [
        knowledgeGraphProvider.overrideWith((ref) => _Memory(const [])),
        automationControllerProvider.overrideWith(
          (ref) => _LockedThenWaiting(),
        ),
      ],
      prepare: opening(
        a,
        after: (tester) async {
          // A riposo: il tocco finto del banco lascerebbe il segno
          // dell'inchiostro sul pulsante.
          tester
              .widget<OutlinedButton>(
                find.byKey(const ValueKey('auto.history.retry')),
              )
              .onPressed!();
        },
      ),
    );
  }, skip: automationPngDir == null);

  testWidgets('storico che non si legge, con i dettagli tecnici 1100x760', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed([a]);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'history-error-details',
      size: const Size(1100, 760),
      home: const _Host(),
      extra: [knowledgeGraphProvider.overrideWith((ref) => _Memory(const []))],
      // Un errore vero di sqflite: il database senza la sua tabella.
      prepare: (tester) async {
        await bench.db.execute('DROP TABLE automation_logs');
        await opening(
          a,
          after: (tester) async {
            // Aperti a riposo: il tocco finto del banco lasciava il segno
            // dell'inchiostro sul pulsante, che a mano non resta.
            tester
                .widget<TextButton>(
                  find.byKey(const ValueKey('auto.history.error.technical')),
                )
                .onPressed!();
          },
        )(tester);
      },
    );
  }, skip: automationPngDir == null);

  // Aperto dalla tastiera il fuoco è sulla più recente; cinque Tab dopo, la
  // riga col fuoco (la fallita delle 12:00) è scesa verso il fondo, e il
  // suo anello resta sopra la sfumatura del bordo, con la sua aria.
  testWidgets('storico lungo, dalla tastiera e sceso col Tab 1100x760', (
    tester,
  ) async {
    final a = automation('a1', name: 'Test rossi ogni ora', cron: '0 * * * *');
    await bench.seed([a], logs: _hourly);
    await drawAutomationPng(
      tester,
      bench: bench,
      name: 'history-long-focus',
      size: const Size(1100, 760),
      home: const _Host(),
      extra: [
        knowledgeGraphProvider.overrideWith(
          (ref) => _Memory(const [], props: _hourlyMemory),
        ),
        automationClockProvider.overrideWith(
          (ref) => AutomationClock(now: () => _hourlyNow, ticking: false),
        ),
      ],
      prepare: opening(
        a,
        tasks: _hourlyTasks,
        byKeyboard: true,
        after: (tester) async {
          for (var i = 0; i < 5; i++) {
            await tester.sendKeyEvent(LogicalKeyboardKey.tab);
            await tester.pump();
          }
        },
      ),
    );
  }, skip: automationPngDir == null);

  // Il toast che porta allo storico, dopo un «Esegui ora» che non è
  // partito: il pulsante è quello dell'area, alto 40, corallo; col fuoco
  // l'anello viola tenue e un velo che scurisce. Stretto, la frase va a capo
  // e il pulsante resta a destra.
  for (final (size, focused) in const [
    (Size(1100, 760), false),
    (Size(1100, 760), true),
    (Size(560, 900), false),
  ]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('il toast con «Storico» ${focused ? 'col fuoco ' : ''}$label', (
      tester,
    ) async {
      await drawAutomationPng(
        tester,
        bench: bench,
        name: focused ? 'toast-focus' : 'toast',
        size: size,
        home: const _Host(),
        prepare: (tester) async {
          showAutomationToast(
            ScaffoldMessenger.of(tester.element(find.byType(_Host))),
            '«Controllo mattutino» non è partita. Il motore AI locale non '
            'rispondeva: avvialo e riprova.',
            actionLabel: 'Storico',
            onAction: () {},
          );
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          if (focused) await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        },
      );
    }, skip: automationPngDir == null);
  }

  for (final size in [const Size(1100, 760), const Size(560, 900)]) {
    final label = '${size.width.toInt()}x${size.height.toInt()}';

    testWidgets('storico lungo, visto dal fondo $label', (tester) async {
      final a = automation(
        'a1',
        name: 'Test rossi ogni ora',
        cron: '0 * * * *',
      );
      await bench.seed([a], logs: _hourly);
      await drawAutomationPng(
        tester,
        bench: bench,
        name: 'history-long',
        size: size,
        home: const _Host(),
        extra: [
          knowledgeGraphProvider.overrideWith(
            (ref) => _Memory(const [], props: _hourlyMemory),
          ),
          automationClockProvider.overrideWith(
            (ref) => AutomationClock(now: () => _hourlyNow, ticking: false),
          ),
        ],
        prepare: opening(
          a,
          tasks: _hourlyTasks,
          after: (tester) async {
            await tester.drag(
              find.byKey(const ValueKey('auto.history.list')),
              const Offset(0, -6000),
            );
          },
        ),
      );
    }, skip: automationPngDir == null);
  }
}
