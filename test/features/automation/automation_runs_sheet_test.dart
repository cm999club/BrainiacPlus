import 'dart:async';

import 'package:brainiac_plus/core/services/automation_engine.dart';
import 'package:brainiac_plus/core/theme/app_icons.dart';
import 'package:brainiac_plus/core/theme/app_theme.dart';
import 'package:brainiac_plus/core/theme/contrast.dart';
import 'package:brainiac_plus/core/theme/graph_node_style.dart';
import 'package:brainiac_plus/features/ai_assistant/controllers/background_agents_provider.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph.dart';
import 'package:brainiac_plus/features/ai_assistant/knowledge/knowledge_graph_controller.dart';
import 'package:brainiac_plus/features/ai_assistant/models/background_task.dart';
import 'package:brainiac_plus/features/ai_assistant/widgets/agents/background_agents_panel.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_controller.dart';
import 'package:brainiac_plus/features/automation/controllers/automation_view_providers.dart';
import 'package:brainiac_plus/features/automation/models/automation.dart';
import 'package:brainiac_plus/features/automation/models/automation_enums.dart';
import 'package:brainiac_plus/features/automation/services/automation_run_facts.dart'
    show agentTaskIdOf;
import 'package:brainiac_plus/features/automation/services/automation_run_summary.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_editor.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_ink.dart';
import 'package:brainiac_plus/features/automation/widgets/automation_runs_sheet.dart';
import 'package:brainiac_plus/features/dashboard/widgets/hud/hud_theme.dart';
import 'package:brainiac_plus/features/settings/models/extended_settings.dart';
import 'package:brainiac_plus/features/settings/providers/extended_settings_provider.dart';
import 'package:brainiac_plus/features/settings/services/extended_settings_storage.dart';
import 'package:brainiac_plus/features/settings/widgets/settings_text.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show DatabaseException;

import 'automation_test_harness.dart';

import '../../support/find_tooltip.dart';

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

/// Un controller che le prime [fails] volte non riesce a leggere lo
/// storico: il database è occupato.
class _FlakyReads extends AutomationController {
  _FlakyReads(this.fails) : super(AutomationEngine());

  int fails;

  @override
  Future<List<AutomationLog>> logsFor(
    String automationId, {
    int limit = 20,
  }) async {
    if (fails > 0) {
      fails--;
      throw _Busy();
    }
    return super.logsFor(automationId, limit: limit);
  }
}

/// Un controller la cui lettura dello storico risponde quando lo dice il
/// test.
class _SlowReads extends AutomationController {
  _SlowReads() : super(AutomationEngine());

  final pending = Completer<List<AutomationLog>>();

  @override
  Future<List<AutomationLog>> logsFor(String automationId, {int limit = 20}) =>
      pending.future;
}

/// Un controller che la prima volta non legge lo storico (il database è
/// occupato) e la seconda risponde quando lo dice il test.
class _FailsThenWaits extends AutomationController {
  _FailsThenWaits() : super(AutomationEngine());

  /// Le letture chieste.
  int reads = 0;
  final pending = Completer<List<AutomationLog>>();

  @override
  Future<List<AutomationLog>> logsFor(
    String automationId, {
    int limit = 20,
  }) async {
    if (reads++ == 0) throw _Busy();
    return pending.future;
  }
}

/// Un controller per cui ogni «Esegui ora» trova l'automazione già al
/// lavoro.
class _AlreadyRunning extends AutomationController {
  _AlreadyRunning() : super(AutomationEngine());

  @override
  Future<RunStart> executeAutomation(String id) async =>
      RunStart.alreadyRunning;
}

/// Un controller il cui motore fallisce ogni esecuzione prima di
/// consegnarla, un minuto dopo la precedente: niente compito in coda, e
/// quindi niente guardia che fermi la successiva.
class _FailingRuns extends AutomationController {
  _FailingRuns() : super(_FailingEngine());
}

class _FailingEngine extends AutomationEngine {
  int runs = 0;

  @override
  Future<AutomationLog> execute(Automation automation) async {
    final at = DateTime(2026, 11, 3, 8).add(Duration(minutes: runs++));
    return AutomationLog(
      id: '${automation.id}-$runs',
      automationId: automation.id,
      executionMode: AutomationMode.hybrid,
      status: AutomationStatus.failed,
      startTime: at,
      endTime: at,
      errorMessage: 'rotta $runs',
    );
  }
}

class _Settings extends ExtendedSettingsController {
  _Settings(ExtendedAppSettings settings) : super(ExtendedSettingsStorage()) {
    state = settings;
  }
}

/// Conta i fogli che si aprono sul navigatore: lo storico, il pannello degli
/// agenti, il dettaglio di un'esecuzione.
class _Sheets extends NavigatorObserver {
  int opened = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is ModalBottomSheetRoute) opened++;
  }
}

const _noInstruction =
    'Nessun esecutore API per Facebook. Dai a questa automazione un campo '
    'config["prompt"] e la eseguirà l\'agente.';

/// L'istruzione di `automation()` del banco.
const _prompt = 'guarda i progetti e dimmi quali hanno test rossi';

BackgroundTask task(
  String id,
  TaskStatus status, {
  DateTime? started,
  DateTime? finished,
  String? error,
  String? summary,
}) => BackgroundTask(
  id: id,
  prompt: _prompt,
  projectPath: null,
  planMode: false,
  status: status,
  createdAt: DateTime(2026, 11, 3, 3),
  startedAt: started,
  finishedAt: finished,
  error: error,
  summary: summary,
);

/// Un'esecuzione consegnata a [taskId], con l'istruzione che ha mandato.
AutomationLog handedOff(
  String automationId,
  String taskId, {
  required DateTime at,
  String? error,
}) => AutomationLog(
  id: '$automationId-${at.hour}',
  automationId: automationId,
  executionMode: AutomationMode.hybrid,
  status: error == null ? AutomationStatus.completed : AutomationStatus.failed,
  startTime: at,
  endTime: at,
  errorMessage: error,
  result: {'agentTaskId': taskId, 'prompt': _prompt},
);

/// La coda sa riprendere i compiti fermi a chiedere, come nella stessa
/// sessione: ha il punto da cui ripartire. Quella del banco non ce l'ha mai
/// (`canResume` legge un registro privato che solo una corsa vera scrive),
/// come la coda vera dopo un riavvio.
Override _inSession({Set<String> except = const {}}) =>
    automationTaskResumableProvider.overrideWith(
      (ref, id) => !except.contains(id),
    );

Finder _row(String logId) => find.byKey(ValueKey('auto.history.run.$logId'));
Finder _part(String logId, String part) =>
    find.byKey(ValueKey('auto.history.run.$logId.$part'));

String _word(WidgetTester tester, String logId) =>
    tester.widget<Text>(_part(logId, 'word')).data!;

/// Le parole delle esecuzioni, dall'alto.
List<String?> _words(WidgetTester tester) => tester
    .widgetList<Text>(
      find.byWidgetPredicate(
        (w) =>
            w is Text &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.endsWith('.word'),
      ),
    )
    .map((t) => t.data)
    .toList();

/// Le chiavi `auto.` che cominciano con [prefix] e finiscono con [suffix].
Finder _keyed({String prefix = 'auto.', String suffix = ''}) =>
    find.byWidgetPredicate((w) {
      final key = w.key;
      return key is ValueKey<String> &&
          key.value.startsWith(prefix) &&
          key.value.endsWith(suffix);
    });

/// Gli «Esegui ora» delle righe (non il «Riprova» della lettura).
Finder _retries() => _keyed(prefix: 'auto.history.run.', suffix: '.retry');

/// Le intestazioni dei giorni.
Finder _days() => _keyed(prefix: 'auto.history.day.');

const _lost =
    'Com\'è finita non lo so più: il compito non è più tra gli agenti in '
    'background.';

/// Le parole che si vedono dentro [of]: i testi semplici e quelli ricchi.
List<String> _visibleTexts(WidgetTester tester, Finder of) => [
  for (final w in tester.widgetList(
    find.descendant(of: of, matching: find.byType(RichText)),
  ))
    (w as RichText).text.toPlainText(),
];

/// La chiave `auto.` più vicina al fuoco della tastiera.
String? _focused() {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context == null) return null;
  String? key;
  final own = context.widget.key;
  if (own is ValueKey<String> && own.value.startsWith('auto.')) {
    return own.value;
  }
  context.visitAncestorElements((element) {
    final k = element.widget.key;
    if (k is ValueKey<String> && k.value.startsWith('auto.')) {
      key = k.value;
      return false;
    }
    return true;
  });
  return key;
}

/// Gli annunci per chi legge lo schermo, dall'inizio del test.
List<String> _listenToAnnouncements(WidgetTester tester) {
  final announced = <String>[];
  _onAnnouncement(tester, (said) => announced.add(said));
  return announced;
}

/// Gli annunci per chi legge lo schermo, dall'inizio del test, ognuno con
/// la chiave `auto.` che aveva il fuoco quando è partito ([_focused]).
List<(String, String?)> _listenWithFocus(WidgetTester tester) {
  final heard = <(String, String?)>[];
  _onAnnouncement(tester, (said) => heard.add((said, _focused())));
  return heard;
}

/// [hear] riceve ogni annuncio per chi legge lo schermo, quando parte.
void _onAnnouncement(WidgetTester tester, void Function(String said) hear) {
  tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
    SystemChannels.accessibility,
    (message) async {
      final m = message! as Map;
      if (m['type'] == 'announce') {
        hear((m['data'] as Map)['message'] as String);
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger
        .setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          null,
        ),
  );
}

/// Tab finché il fuoco non arriva alla chiave `auto.` [key].
Future<void> _tabTo(WidgetTester tester, String key) async {
  for (var i = 0; i < 12 && _focused() != key; i++) {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  expect(_focused(), key);
}

void main() {
  late AutomationTestBench bench;

  /// Le automazioni che «Correggi» ha chiesto di aprire nell'editor, e il
  /// campo su cui.
  late List<Automation> fixed;
  late List<AutomationEditorFocus> fixFocus;

  setUp(() async {
    bench = await AutomationTestBench.open();
    fixed = [];
    fixFocus = [];
  });
  tearDown(() => bench.close());

  /// Una pagina con «apri», che apre lo storico di [target]; la coda ha
  /// [tasks] e la memoria degli agenti [recorded] (o [remembered], con le
  /// proprietà di ognuna) prima del clic.
  ///
  /// [byKeyboard]: col fuoco su «apri», Ctrl+H, come dalla riga; se no un
  /// clic. [gesture], quando c'è, è il gesto che apre, al posto di tutti e
  /// due. [firstFrame]: dopo il gesto, un fotogramma solo. [observers]
  /// guardano il navigatore della pagina.
  Future<void> open(
    WidgetTester tester,
    Automation target, {
    List<BackgroundTask> tasks = const [],
    List<String> recorded = const [],
    Map<String, Map<String, String>> remembered = const {},
    List<Override> extra = const [],
    ThemeMode theme = ThemeMode.dark,
    bool settle = true,
    bool realFix = false,
    bool byKeyboard = false,
    bool firstFrame = false,
    Size size = const Size(1100, 1200),
    Future<void> Function()? beforeTap,
    Future<void> Function()? gesture,
    List<NavigatorObserver> observers = const [],
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      bench.scope(
        extra: [
          knowledgeGraphProvider.overrideWith(
            (ref) => _Memory(recorded, props: remembered),
          ),
          // L'editor dall'unica strada che lo apre, contato invece che
          // aperto: con che cosa, e su quale campo.
          if (!realFix)
            automationEditorOpenerProvider.overrideWithValue(
              AutomationEditorOpener(
                show: (context, request) async {
                  fixed.add(request.original!);
                  fixFocus.add(request.focus);
                  return null;
                },
              ),
            ),
          ...extra,
        ],
        child: MaterialApp(
          theme: ThemeData(brightness: Brightness.light),
          darkTheme: ThemeData(brightness: Brightness.dark),
          themeMode: theme,
          navigatorObservers: observers,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                // Il controller legge il database prima del clic.
                ref.watch(automationControllerProvider);
                // Ctrl+H, come sulla riga col fuoco.
                return CallbackShortcuts(
                  bindings: {
                    const SingleActivator(
                      LogicalKeyboardKey.keyH,
                      control: true,
                    ): () =>
                        showAutomationHistory(context, target),
                  },
                  child: TextButton(
                    onPressed: () => showAutomationHistory(context, target),
                    child: const Text('apri'),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    if (tasks.isNotEmpty) {
      ProviderScope.containerOf(
        tester.element(find.text('apri')),
      ).read(backgroundAgentQueueProvider);
      bench.queue.put(tasks);
    }
    if (beforeTap != null) await beforeTap();
    if (gesture != null) {
      await gesture();
    } else if (byKeyboard) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyH);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    } else {
      await tester.tap(find.text('apri'));
    }
    if (firstFrame) {
      await tester.pump();
    } else if (settle) {
      await tester.pumpAndSettle();
    } else {
      // Una rotella che gira non si ferma mai: si aspetta l'apertura.
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.text('apri')));

  testWidgets('in testata il nome, e quando parte la prossima volta; a voce '
      'il «·» è una virgola', (tester) async {
    final handle = tester.ensureSemantics();
    final a = automation('a1');
    await bench.seed([a]);
    await open(tester, a);

    expect(find.text('Storico · «Controllo mattutino»'), findsOneWidget);
    // Il titolo, che nomina il foglio, si dice con la virgola come la riga
    // sotto: è la regola di tutte le parole dell'area.
    expect(
      tester.getSemantics(find.text('Storico · «Controllo mattutino»')).label,
      'Storico, «Controllo mattutino»',
    );
    final schedule = find.byKey(const ValueKey('auto.history.schedule'));
    expect(
      tester.widget<Text>(schedule).data,
      'Ogni giorno alle 08:00 · prossima oggi alle 08:00',
    );
    expect(
      tester.getSemantics(schedule).label,
      'Ogni giorno alle 08:00, prossima oggi alle 08:00',
    );
    handle.dispose();
  });

  testWidgets('dalla più recente, una volta sola anche se è su disco e in '
      'memoria', (tester) async {
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        runLog('a1', hour: 1, taskId: 'bgtask:1'),
        runLog('a1', hour: 5, error: 'Connection refused'),
        runLog('a1', hour: 3, taskId: 'bgtask:3'),
      ],
    );
    await open(tester, a);

    // Il controller le ha lette anche in memoria all'avvio: compaiono una
    // volta ciascuna.
    for (final id in ['a1-1', 'a1-3', 'a1-5']) {
      expect(_row(id), findsOneWidget);
    }
    final top = [
      for (final id in ['a1-5', 'a1-3', 'a1-1']) tester.getTopLeft(_row(id)).dy,
    ];
    expect(top, orderedEquals([...top]..sort()));
    expect(_word(tester, 'a1-5'), 'Fallita');
    // La data la dice l'intestazione del giorno.
    expect(tester.widget<Text>(_part('a1-5', 'time')).data, '2 h fa · 05:00');
  });

  group('historyDayLabel', () {
    final now = DateTime(2026, 11, 4, 9, 30);

    test('lo stesso giorno è «Oggi», dalla mezzanotte', () {
      expect(historyDayLabel(DateTime(2026, 11, 4, 0, 5), now), 'Oggi');
      expect(historyDayLabel(DateTime(2026, 11, 4, 9, 29), now), 'Oggi');
    });

    test('il giorno prima è «Ieri», anche a cavallo dell\'anno', () {
      expect(historyDayLabel(DateTime(2026, 11, 3, 23, 59), now), 'Ieri');
      expect(historyDayLabel(DateTime(2026, 11, 3, 0, 1), now), 'Ieri');
      expect(
        historyDayLabel(DateTime(2025, 12, 31, 22), DateTime(2026, 1, 1, 8)),
        'Ieri',
      );
    });

    test('prima ancora: il giorno della settimana, il giorno e il mese', () {
      expect(
        historyDayLabel(DateTime(2026, 11, 2, 14), now),
        'lunedì 2 novembre',
      );
      expect(
        historyDayLabel(DateTime(2026, 10, 31, 20), now),
        'sabato 31 ottobre',
      );
    });

    test('di un altro anno, con l\'anno', () {
      expect(
        historyDayLabel(DateTime(2025, 12, 30, 21), DateTime(2026, 1, 2, 8)),
        'martedì 30 dicembre 2025',
      );
    });
  });

  testWidgets('per giorno: un\'intestazione sopra le esecuzioni di ogni '
      'giorno, e la riga dice l\'ora senza la data', (tester) async {
    final handle = tester.ensureSemantics();
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        runLog('a1', hour: 5, error: 'rotta'),
        AutomationLog(
          id: 'a1-ieri',
          automationId: 'a1',
          executionMode: AutomationMode.hybrid,
          status: AutomationStatus.failed,
          startTime: DateTime(2026, 11, 2, 14),
          endTime: DateTime(2026, 11, 2, 14),
          errorMessage: 'rotta',
        ),
      ],
    );
    await open(tester, a);

    expect(_days(), findsNWidgets(2));
    final today = find.byKey(const ValueKey('auto.history.day.2026-11-03'));
    final yesterday = find.byKey(const ValueKey('auto.history.day.2026-11-02'));
    expect(
      find.descendant(of: today, matching: find.text('Oggi')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: yesterday, matching: find.text('Ieri')),
      findsOneWidget,
    );
    // Ognuna sopra le sue esecuzioni.
    final tops = [
      for (final f in [today, _row('a1-5'), yesterday, _row('a1-ieri')])
        tester.getTopLeft(f).dy,
    ];
    expect(tops, orderedEquals([...tops]..sort()));
    // Più aria sopra un giorno nuovo (16) che fra le sue righe (8); la prima
    // intestazione sta in cima, senza aria in più.
    expect(
      tester.getTopLeft(yesterday).dy - tester.getBottomLeft(_row('a1-5')).dy,
      16,
    );
    expect(
      tester.getTopLeft(_row('a1-ieri')).dy -
          tester.getBottomLeft(yesterday).dy,
      8,
    );
    expect(
      tester.getTopLeft(today).dy -
          tester.getTopLeft(find.byKey(const ValueKey('auto.history.list'))).dy,
      16,
    );
    // Per chi legge lo schermo è un titolo.
    expect(
      tester.getSemantics(today),
      isSemantics(label: 'Oggi', isHeader: true),
    );
    final style = tester
        .widget<Text>(find.descendant(of: today, matching: find.text('Oggi')))
        .style!;
    expect(style.fontSize, 12);
    expect(style.fontWeight, FontWeight.w600);
    expect(style.color, AutomationInk.muted);
    expect(style.letterSpacing, 0.2);

    // Oggi quanto fa e l'ora, gli altri giorni l'ora e basta.
    expect(tester.widget<Text>(_part('a1-5', 'time')).data, '2 h fa · 05:00');
    expect(tester.widget<Text>(_part('a1-ieri', 'time')).data, '14:00');
    // L'etichetta invece resta intera: l'intestazione non si sente insieme
    // alla riga.
    expect(
      tester.getSemantics(_row('a1-ieri')).label,
      startsWith('Fallita, 17 h fa, 02/11 14:00.'),
    );
    handle.dispose();
  });

  testWidgets('una fila di «Affidata all\'agente» dice una volta sola che '
      'non si sa com\'è finita; le etichette lo dicono tutte', (tester) async {
    final handle = tester.ensureSemantics();
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        for (final h in [1, 2, 3, 5])
          runLog('a1', hour: h, taskId: 'bgtask:$h'),
        runLog('a1', hour: 4, error: 'rotta'),
      ],
    );
    await open(tester, a);

    // Dalla più recente: le 05 da sola, la fallita delle 04 che rompe la
    // fila, poi le 03, le 02 e le 01 di fila.
    expect(_part('a1-5', 'sentence'), findsOneWidget);
    expect(_part('a1-3', 'sentence'), findsOneWidget);
    expect(_part('a1-2', 'sentence'), findsNothing);
    expect(_part('a1-1', 'sentence'), findsNothing);
    expect(find.text(_lost), findsNWidgets(2));
    for (final id in ['a1-5', 'a1-3', 'a1-2', 'a1-1']) {
      expect(_word(tester, id), 'Affidata all\'agente', reason: id);
      expect(tester.getSemantics(_row(id)).label, contains(_lost), reason: id);
    }
    handle.dispose();
  });

  testWidgets('sotto un giorno nuovo la fila ricomincia: la prima del '
      'giorno dice di nuovo il perché', (tester) async {
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        runLog('a1', hour: 1, taskId: 'bgtask:1'),
        handedOff('a1', 'bgtask:0', at: DateTime(2026, 11, 2, 23)),
      ],
    );
    await open(tester, a);

    expect(_days(), findsNWidgets(2));
    expect(_part('a1-1', 'sentence'), findsOneWidget);
    expect(_part('a1-23', 'sentence'), findsOneWidget);
  });

  testWidgets('l\'ora e la durata nel carattere della pagina, a cifre '
      'tabellari; i «Dettagli tecnici» restano in monospace', (tester) async {
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        runLog('a1', hour: 5, error: 'Connection refused'),
        runLog('a1', hour: 4, taskId: 'bgtask:4'),
      ],
    );
    await open(
      tester,
      a,
      tasks: [
        task(
          'bgtask:4',
          TaskStatus.completed,
          started: DateTime(2026, 11, 3, 4, 0, 5),
          finished: DateTime(2026, 11, 3, 4, 1, 45),
        ),
      ],
    );

    for (final part in ['time', 'duration']) {
      final style = tester.widget<Text>(_part('a1-4', part)).style!;
      expect(style.fontFamily, isNull, reason: part);
      expect(
        style.fontFeatures,
        contains(const FontFeature.tabularFigures()),
        reason: part,
      );
      expect(style.fontSize, 12, reason: part);
      expect(style.color, AutomationInk.muted, reason: part);
    }

    await tester.tap(_part('a1-5', 'technical'));
    await tester.pumpAndSettle();
    final raw = tester.widget<SelectableText>(
      find.descendant(
        of: _part('a1-5', 'raw'),
        matching: find.byType(SelectableText),
      ),
    );
    expect(raw.style!.fontFamily, 'monospace');
  });

  testWidgets('la parola segue il compito in background, dal vivo', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:9')]);
    await open(tester, a, tasks: [task('bgtask:9', TaskStatus.queued)]);

    expect(_word(tester, 'a1-3'), 'In coda');

    bench.queue.setStatus('bgtask:9', TaskStatus.running);
    await tester.pump();
    expect(_word(tester, 'a1-3'), 'In corso');

    bench.queue.setStatus('bgtask:9', TaskStatus.completed);
    await tester.pumpAndSettle();
    expect(_word(tester, 'a1-3'), 'Completata');

    bench.queue.setStatus('bgtask:9', TaskStatus.failed, error: 'boom');
    await tester.pumpAndSettle();
    expect(_word(tester, 'a1-3'), 'Fallita');
    expect(find.text('Non è riuscita: boom.'), findsOneWidget);
  });

  testWidgets('quando un\'esecuzione cambia lo dice a voce, una volta; le '
      'righe non sono regioni vive', (tester) async {
    final announced = _listenToAnnouncements(tester);
    final handle = tester.ensureSemantics();
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        runLog('a1', hour: 3, taskId: 'bgtask:9'),
        runLog('a1', hour: 1, taskId: 'bgtask:1'),
      ],
    );
    await open(
      tester,
      a,
      tasks: [
        task('bgtask:9', TaskStatus.queued),
        task(
          'bgtask:1',
          TaskStatus.completed,
          started: DateTime(2026, 11, 3, 1),
          finished: DateTime(2026, 11, 3, 1, 2),
        ),
      ],
    );
    // Aprire non è una novità.
    expect(announced, isEmpty);

    bench.queue.setStatus('bgtask:9', TaskStatus.running);
    await tester.pump();
    await tester.pump();
    expect(announced, ['Esecuzione delle 03:00: in corso.']);

    bench.queue.setStatus('bgtask:9', TaskStatus.completed);
    await tester.pumpAndSettle();
    expect(announced, [
      'Esecuzione delle 03:00: in corso.',
      'Esecuzione delle 03:00: completata.',
    ]);

    // L'ora che scorre cambia le parole della riga: una regione viva le
    // ripeterebbe a ogni minuto.
    for (final id in ['a1-3', 'a1-1']) {
      expect(
        tester.getSemantics(_row(id)),
        isNot(isSemantics(isLiveRegion: true)),
      );
    }
    handle.dispose();
  });

  group('su Linux, all\'apertura lo storico dice cos\'è: una volta', () {
    // Su Linux il motore passa ad ATK solo etichetta e valore: né il nome
    // del foglio né un ruolo di dialogo arrivano a Orca, e lo storico si
    // apriva muto. Altrove la piattaforma ha i suoi modi, e un annuncio in
    // più sarebbe un doppione.
    final linux = TargetPlatformVariant.only(TargetPlatform.linux);

    testWidgets('quante esecuzioni, com\'è andata la più recente e quando', (
      tester,
    ) async {
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          runLog('a1', hour: 5, error: 'rotta'),
          runLog('a1', hour: 3, taskId: 'bgtask:3'),
        ],
      );
      await open(tester, a);
      await tester.pump(const Duration(seconds: 1));

      expect(announced, [
        'Storico di «Controllo mattutino»: 2 esecuzioni, la più recente '
            'fallita, 2 h fa.',
      ]);
    }, variant: linux);

    testWidgets('una sola si dice «1 esecuzione», con la parola dal vivo e '
        'senza «la più recente»; dopo si sente solo quello che cambia', (
      tester,
    ) async {
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:9')]);
      await open(tester, a, tasks: [task('bgtask:9', TaskStatus.queued)]);

      // «La più recente» di una sola non diceva niente.
      const opening =
          'Storico di «Controllo mattutino»: 1 esecuzione, in coda, 4 h fa.';
      expect(announced, [opening]);

      // L'apertura non si ridice a ogni disegno: dopo, solo le novità.
      bench.queue.setStatus('bgtask:9', TaskStatus.running);
      await tester.pump();
      await tester.pump();
      expect(announced, [opening, 'Esecuzione delle 03:00: in corso.']);
    }, variant: linux);

    testWidgets('oltre il limite: «le ultime 20 esecuzioni»', (tester) async {
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          for (var h = 0; h < 22; h++)
            AutomationLog(
              id: 'a1-ieri-$h',
              automationId: 'a1',
              executionMode: AutomationMode.hybrid,
              status: AutomationStatus.failed,
              startTime: DateTime(2026, 11, 2, h),
              endTime: DateTime(2026, 11, 2, h),
              errorMessage: 'rotta $h',
            ),
        ],
      );
      await open(tester, a);

      expect(announced, [
        'Storico di «Controllo mattutino»: le ultime 20 esecuzioni, la più '
            'recente fallita, 10 h fa.',
      ]);
    }, variant: linux);

    testWidgets('di più di una settimana fa: il giorno e l\'ora, come la '
        'riga, non la data nuda', (tester) async {
      // Prima: «… la più recente fallita, 22/10/2026.».
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          AutomationLog(
            id: 'a1-vecchia',
            automationId: 'a1',
            executionMode: AutomationMode.hybrid,
            status: AutomationStatus.failed,
            startTime: DateTime(2026, 10, 22, 3),
            endTime: DateTime(2026, 10, 22, 3),
            errorMessage: 'rotta',
          ),
        ],
      );
      await open(tester, a);

      expect(announced, [
        'Storico di «Controllo mattutino»: 1 esecuzione, fallita, il 22/10 '
            'alle 03:00.',
      ]);
    }, variant: linux);

    testWidgets('mai eseguita', (tester) async {
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a);

      expect(announced, [
        'Storico di «Controllo mattutino»: non è mai stata eseguita.',
      ]);
    }, variant: linux);

    testWidgets('mai eseguita e senza istruzione: anche il rimedio, e dove '
        'sta', (tester) async {
      // Il fuoco va su «Chiudi»: «Scrivi cosa deve fare» viene dopo.
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1', prompt: null);
      await bench.seed([a]);
      await open(tester, a);

      expect(announced, [
        'Storico di «Controllo mattutino»: non è mai stata eseguita. Manca '
            'l\'istruzione: «Scrivi cosa deve fare» è qui sotto.',
      ]);
    }, variant: linux);

    testWidgets('quando non si legge; «Riprova» dalla tastiera, riuscito, '
        'porta il fuoco alla prima esecuzione e poi dice cos\'è', (
      tester,
    ) async {
      // Prima «Riprova» spariva sotto una rotella, il fuoco cadeva su
      // «Chiudi» e Orca non sentiva niente: un Invio dopo chiudeva lo
      // storico.
      final heard = _listenWithFocus(tester);
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:3')]);
      await open(
        tester,
        a,
        tasks: [task('bgtask:3', TaskStatus.queued)],
        extra: [
          automationControllerProvider.overrideWith((ref) => _FlakyReads(1)),
        ],
      );

      const unreadable =
          'Storico di «Controllo mattutino»: non riesco a leggerlo.';
      expect([for (final (said, _) in heard) said], [unreadable]);

      await _tabTo(tester, 'auto.history.retry');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(_row('a1-3'), findsOneWidget);
      expect(_focused(), 'auto.history.run.a1-3');
      // L'apertura una volta, e dopo il fuoco: un fuoco che arriva dopo la
      // interromperebbe.
      expect(heard.skip(1), [
        (
          'Storico di «Controllo mattutino»: 1 esecuzione, in coda, 4 h fa.',
          'auto.history.run.a1-3',
        ),
      ]);
    }, variant: linux);
  });

  group('altrove l\'apertura non si annuncia', () {
    testWidgets('con le esecuzioni', (tester) async {
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 3, error: 'rotta')]);
      await open(tester, a);
      expect(_row('a1-3'), findsOneWidget);
      expect(announced, isEmpty);
    });

    testWidgets('mai eseguita', (tester) async {
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a);
      expect(find.byKey(const ValueKey('auto.history.empty')), findsOneWidget);
      expect(announced, isEmpty);
    });

    testWidgets('quando non si legge', (tester) async {
      final announced = _listenToAnnouncements(tester);
      final a = automation('a1');
      await bench.seed([a]);
      await open(
        tester,
        a,
        extra: [
          automationControllerProvider.overrideWith((ref) => _FlakyReads(1)),
        ],
      );
      expect(find.byKey(const ValueKey('auto.history.error')), findsOneWidget);
      expect(announced, isEmpty);
    });
  });

  testWidgets('il titolo dà il nome al foglio: «Storico, «nome»»', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final a = automation('a1');
    await bench.seed([a]);
    await open(tester, a);

    // Il nodo che nomina la finestra del foglio, come il titolo
    // dell'editor: senza, il foglio si chiamava solo «Dialog». A voce la
    // virgola dove a vista c'è il «·».
    expect(
      tester.getSemantics(find.text('Storico · «Controllo mattutino»')),
      isSemantics(
        label: 'Storico, «Controllo mattutino»',
        isHeader: true,
        namesRoute: true,
      ),
    );
    handle.dispose();
  });

  testWidgets('un\'esecuzione che parte con lo storico aperto compare in '
      'cima', (tester) async {
    final a = automation('a1');
    final old = AutomationLog(
      id: 'a1-vecchia',
      automationId: 'a1',
      executionMode: AutomationMode.hybrid,
      status: AutomationStatus.failed,
      startTime: DateTime(2026, 11, 1, 3),
      endTime: DateTime(2026, 11, 1, 3),
      errorMessage: 'Connection refused',
    );
    await bench.seed([a], logs: [old]);
    await open(tester, a);

    // Come «Esegui ora» dalla riga: il controller consegna, registra, e lo
    // storico aperto lo vede passare dallo stato.
    unawaited(
      containerOf(
        tester,
      ).read(automationControllerProvider.notifier).executeAutomation('a1'),
    );
    await tester.pumpAndSettle();

    final words = tester
        .widgetList<Text>(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.endsWith('.word'),
          ),
        )
        .map((t) => t.data)
        .toList();
    expect(words, ['In coda', 'Fallita']);
  });

  testWidgets('fallita senza istruzione: la frase, «Correggi» e il testo '
      'grezzo sotto «Dettagli tecnici»', (tester) async {
    final a = automation('a1', prompt: null);
    await bench.seed([a], logs: [runLog('a1', hour: 3, error: _noInstruction)]);
    await open(tester, a);

    expect(
      find.text('Non aveva un\'istruzione: scrivi cosa deve fare.'),
      findsOneWidget,
    );
    expect(_part('a1-3', 'fix'), findsOneWidget);
    // Un difetto dell'automazione: la croce rossa, e la frase da errore.
    expect(
      find.descendant(of: _row('a1-3'), matching: find.byIcon(AppIcons.close)),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(_part('a1-3', 'sentence')).style!.color,
      SettingsText.errorColor,
    );
    // Il testo grezzo non sta in vista: è lì sotto, a richiesta.
    expect(_part('a1-3', 'raw'), findsNothing);

    await tester.tap(_part('a1-3', 'technical'));
    await tester.pumpAndSettle();

    final raw = tester.widget<SelectableText>(
      find.descendant(
        of: _part('a1-3', 'raw'),
        matching: find.byType(SelectableText),
      ),
    );
    expect(raw.data, _noInstruction);

    await tester.tap(_part('a1-3', 'technical'));
    await tester.pumpAndSettle();
    expect(_part('a1-3', 'raw'), findsNothing);
  });

  testWidgets('«Correggi» solo finché l\'istruzione manca davvero, e senza '
      'più il rimedio da fare', (tester) async {
    // L'istruzione nel frattempo è stata scritta: quella fallita resta a
    // dire cosa le mancava, senza un rimedio da applicare.
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, error: _noInstruction)]);
    await open(tester, a);

    expect(
      tester.widget<Text>(_part('a1-3', 'sentence')).data,
      'Non aveva un\'istruzione.',
    );
    expect(_part('a1-3', 'fix'), findsNothing);
  });

  testWidgets('fallita per il motore: il rimedio a parole, niente '
      '«Correggi», e mai il rosso', (tester) async {
    final a = automation('a1', prompt: null);
    await bench.seed(
      [a],
      logs: [runLog('a1', hour: 3, error: 'Connection refused')],
    );
    await open(tester, a);

    expect(
      find.text('Il motore AI locale non rispondeva: avvialo e riprova.'),
      findsOneWidget,
    );
    expect(_part('a1-3', 'fix'), findsNothing);
    // Fermata da fuori: la spina staccata, nel tono neutro, e la frase nel
    // corpo, non nel rosso degli errori.
    expect(_word(tester, 'a1-3'), 'Fallita');
    expect(
      find.descendant(of: _row('a1-3'), matching: find.byIcon(AppIcons.unplug)),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(_part('a1-3', 'sentence')).style!.color,
      isNot(SettingsText.errorColor),
    );
  });

  testWidgets('«Correggi» chiude lo storico e apre l\'editor su questa '
      'automazione', (tester) async {
    final a = automation('a1', prompt: null);
    await bench.seed([a], logs: [runLog('a1', hour: 3, error: _noInstruction)]);
    await open(tester, a);

    await tester.tap(_part('a1-3', 'fix'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('auto.history')), findsNothing);
    // Dall'unica strada che apre l'editor, con il cursore su «Cosa deve
    // fare».
    expect(fixed.map((x) => x.id), ['a1']);
    expect(fixFocus, [AutomationEditorFocus.instruction]);
  });

  testWidgets('«Correggi» vero: l\'editor si apre con il cursore su «Cosa '
      'deve fare»', (tester) async {
    final a = automation('a1', prompt: null);
    await bench.seed([a], logs: [runLog('a1', hour: 3, error: _noInstruction)]);
    await open(tester, a, realFix: true);

    await tester.tap(_part('a1-3', 'fix'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.byKey(const ValueKey('auto.history')), findsNothing);
    expect(find.byKey(const ValueKey('auto.editor.dialog')), findsOneWidget);
    expect(_focused(), 'auto.editor.instruction');
  });

  testWidgets('«Correggi» col fuoco resta leggibile: il velo scurisce il '
      'corallo, non lo schiarisce', (tester) async {
    final a = automation('a1', prompt: null);
    await bench.seed([a], logs: [runLog('a1', hour: 3, error: _noInstruction)]);
    await open(tester, a);

    final button = tester.widget<FilledButton>(_part('a1-3', 'fix'));
    final ink = onColor(HudTheme.accent);
    for (final state in [
      WidgetState.focused,
      WidgetState.hovered,
      WidgetState.pressed,
    ]) {
      final veil = button.style!.overlayColor!.resolve({state})!;
      expect(
        contrastRatio(ink, Color.alphaBlend(veil, HudTheme.accent)),
        greaterThanOrEqualTo(contrastRatio(ink, HudTheme.accent)),
        reason: '$state',
      );
    }
  });

  testWidgets('bloccata: chi l\'ha fermata nella parola, il motivo sotto', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        handedOff(
          'a1',
          'bgtask:1',
          at: DateTime(2026, 11, 3, 3),
          error: 'Bloccata dal controllo di sicurezza: comando distruttivo',
        ),
      ],
    );
    await open(
      tester,
      a,
      tasks: [
        task('bgtask:1', TaskStatus.failed, error: 'comando distruttivo'),
      ],
    );

    expect(_word(tester, 'a1-3'), 'Bloccata dal controllo di sicurezza');
    expect(find.text('Motivo: comando distruttivo.'), findsOneWidget);
    // L'istruzione è ancora quella bloccata: si corregge.
    expect(_part('a1-3', 'fix'), findsOneWidget);
    // Il resoconto intero sta nel pannello degli agenti.
    expect(_part('a1-3', 'open'), findsOneWidget);

    // La riga intera apre l'esecuzione, ma i pulsanti dentro fanno la loro
    // cosa: «Dettagli tecnici» apre i dettagli, non il pannello.
    await tester.tap(_part('a1-3', 'technical'));
    await tester.pumpAndSettle();
    expect(_part('a1-3', 'raw'), findsOneWidget);
    expect(find.byType(BackgroundAgentsPanel), findsNothing);
  });

  testWidgets('la durata solo quando è vera: mai per una consegna, mai '
      '«0 s»', (tester) async {
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        runLog('a1', hour: 2, taskId: 'bgtask:2'),
        runLog('a1', hour: 4, taskId: 'bgtask:4'),
        runLog('a1', hour: 6, taskId: 'bgtask:6'),
      ],
    );
    await open(
      tester,
      a,
      tasks: [
        task(
          'bgtask:4',
          TaskStatus.completed,
          started: DateTime(2026, 11, 3, 4, 0, 5),
          finished: DateTime(2026, 11, 3, 4, 1, 45),
          summary: 'Due progetti hanno test rossi: **rete7** e brainiac.',
        ),
        task('bgtask:6', TaskStatus.queued),
      ],
    );

    expect(tester.widget<Text>(_part('a1-4', 'duration')).data, '1 min 40 s');
    expect(
      find.text('Due progetti hanno test rossi: rete7 e brainiac.'),
      findsOneWidget,
    );
    // In coda: niente da misurare. Consegnata e sparita dalla coda: il log
    // misura la consegna, non il lavoro.
    expect(_part('a1-6', 'duration'), findsNothing);
    expect(_part('a1-2', 'duration'), findsNothing);
    expect(find.textContaining(RegExp(r'\b0 ?s\b')), findsNothing);
  });

  testWidgets('consegnata e non più in coda né in memoria: lo dice, e '
      'nessun posto dove andare', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(tester, a);

    expect(_word(tester, 'a1-3'), 'Affidata all\'agente');
    expect(
      find.text(
        'Com\'è finita non lo so più: il compito non è più tra gli agenti in '
        'background.',
      ),
      findsOneWidget,
    );
    expect(_part('a1-3', 'open'), findsNothing);
    expect(
      tester.getSemantics(_row('a1-3')),
      isNot(isSemantics(isButton: true)),
    );
  });

  testWidgets('uscita dalla coda: l\'esito resta quello vero, dalla memoria '
      'degli agenti', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(
      tester,
      a,
      tasks: [
        task(
          'bgtask:1',
          TaskStatus.completed,
          started: DateTime(2026, 11, 3, 3, 0, 5),
          finished: DateTime(2026, 11, 3, 3, 1, 45),
          summary: 'Tutto verde.',
        ),
      ],
      remembered: {
        'bgtask:1': {
          'outcome': 'completed',
          'durationMs': '100000',
          'steps': '4',
          'summary': 'Tutto verde.',
          'verdict': 'passed',
          'stopCode': 'done',
        },
      },
    );
    expect(_word(tester, 'a1-3'), 'Completata');

    // La coda tiene solo gli ultimi compiti finiti: questo se ne va.
    bench.queue.put(const []);
    await tester.pumpAndSettle();

    expect(_word(tester, 'a1-3'), 'Completata');
    expect(tester.widget<Text>(_part('a1-3', 'duration')).data, '1 min 40 s');
    expect(find.text('Tutto verde.'), findsOneWidget);
    expect(find.textContaining('Com\'è finita'), findsNothing);
    expect(findTooltip('Apri il dettaglio dell\'esecuzione'), findsOneWidget);
  });

  testWidgets('«Apri l\'esecuzione» apre il pannello degli agenti per una '
      'in coda, sopra lo storico', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(tester, a, tasks: [task('bgtask:1', TaskStatus.queued)]);

    expect(
      findTooltip('Apri il pannello degli agenti in background'),
      findsOneWidget,
    );
    await tester.tap(_part('a1-3', 'open'));
    await tester.pumpAndSettle();

    expect(find.byType(BackgroundAgentsPanel), findsOneWidget);
    expect(find.byKey(const ValueKey('auto.history')), findsOneWidget);
  });

  testWidgets('una finita e registrata porta al dettaglio dell\'esecuzione', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(tester, a, recorded: ['bgtask:1']);

    expect(findTooltip('Apri il dettaglio dell\'esecuzione'), findsOneWidget);
    // Dove porta, nell'etichetta: il suggerimento su Linux non arriva.
    final row = tester.getSemantics(_row('a1-3'));
    expect(row.label, endsWith(' Apri il dettaglio dell\'esecuzione.'));
    expect(row.getSemanticsData().hint, isEmpty);
    handle.dispose();
    expect(find.textContaining('Com\'è finita'), findsNothing);

    await tester.tap(_part('a1-3', 'open'));
    await tester.pumpAndSettle();

    // Il dettaglio della memoria degli agenti, sopra lo storico: non il
    // pannello della coda, che quel compito non lo tiene più.
    expect(find.byKey(const ValueKey('runDetail.tone')), findsOneWidget);
    expect(find.byType(BackgroundAgentsPanel), findsNothing);
    expect(find.byKey(const ValueKey('auto.history')), findsOneWidget);

    // Esc chiude il dettaglio e torna allo storico.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('runDetail.tone')), findsNothing);
    expect(find.byKey(const ValueKey('auto.history')), findsOneWidget);
  });

  testWidgets('«Serve te» dal vivo: «Rispondi» apre il pannello degli '
      'agenti, sopra lo storico', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(
      tester,
      a,
      tasks: [
        task(
          'bgtask:1',
          TaskStatus.needsInput,
          started: DateTime(2026, 11, 3, 3, 0, 4),
          summary: 'Posso cancellare la cartella build/?',
        ),
      ],
      extra: [_inSession()],
    );

    expect(_word(tester, 'a1-3'), 'Serve te');
    final reply = _part('a1-3', 'reply');
    expect(reply, findsOneWidget);
    expect(
      find.descendant(of: reply, matching: find.text('Rispondi')),
      findsOneWidget,
    );
    // Aspetta una risposta: rifarla da capo butterebbe via la domanda.
    expect(_retries(), findsNothing);
    expect(
      find.descendant(of: reply, matching: find.byIcon(AppIcons.chat)),
      findsOneWidget,
    );

    await tester.tap(reply);
    await tester.pumpAndSettle();

    expect(find.byType(BackgroundAgentsPanel), findsOneWidget);
    expect(find.byKey(const ValueKey('auto.history')), findsOneWidget);
  });

  testWidgets('ferma a chiedere ma uscita dalla coda: nessun «Rispondi», '
      'non c\'è più nessuno che aspetta; «Esegui ora» la rifà', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(
      tester,
      a,
      remembered: {
        'bgtask:1': {
          'outcome': 'stopped',
          'summary': 'Posso cancellare la cartella build/?',
        },
      },
    );

    expect(_word(tester, 'a1-3'), 'Fermata a chiedere');
    expect(_part('a1-3', 'reply'), findsNothing);
    expect(_part('a1-3', 'retry'), findsOneWidget);
  });

  testWidgets('ferma a chiedere dopo un riavvio: la coda la tiene ma non sa '
      'più riprenderla, e lo storico non la presenta viva', (tester) async {
    // La coda del banco non ha il punto da cui ripartire, come quella vera
    // dopo un riavvio: il pannello degli agenti offre solo «Ricomincia».
    // Prima lo storico diceva «Serve te» con «Rispondi», come la riga.
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(
      tester,
      a,
      tasks: [
        task(
          'bgtask:1',
          TaskStatus.needsInput,
          started: DateTime(2026, 11, 3, 3, 0, 4),
          summary: 'Posso cancellare la cartella build/?',
        ),
      ],
    );

    expect(_word(tester, 'a1-3'), 'Fermata a chiedere');
    expect(_part('a1-3', 'reply'), findsNothing);
    // La strada è «Esegui ora», qui: «Ricomincia» del pannello farebbe un
    // compito che l'automazione non vede.
    expect(
      tester.widget<Text>(_part('a1-3', 'sentence')).data,
      'Si è fermata a chiedere, ma non si può più riprendere: «Esegui ora» '
      'la rifà da capo.',
    );
    // Quello che chiedeva resta, citato: si legge prima di rifarla.
    expect(_part('a1-3', 'answer'), findsOneWidget);
    // La mano neutra, col bordo delle chiuse: non chiede più niente a te.
    final hand = tester.widget<Icon>(
      find.descendant(of: _row('a1-3'), matching: find.byIcon(AppIcons.hand)),
    );
    expect(hand.color, GraphNodeStyle.neutral);
    // Porta ancora al pannello degli agenti: la domanda intera si legge lì.
    expect(_part('a1-3', 'open'), findsOneWidget);
  });

  group('un glifo, un significato', () {
    /// Il bordo della riga [logId]: il primo riquadro dipinto sotto di lei.
    Color edgeOf(WidgetTester tester, String logId) {
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: _row(logId),
              matching: find.byWidgetPredicate(
                (w) =>
                    w is DecoratedBox &&
                    w.position == DecorationPosition.background &&
                    w.decoration is BoxDecoration &&
                    (w.decoration as BoxDecoration).border is Border,
              ),
            )
            .first,
      );
      return ((box.decoration as BoxDecoration).border! as Border).top.color;
    }

    /// Il glifo [icon] della riga [logId].
    Icon glyphOf(WidgetTester tester, String logId, IconData icon) =>
        tester.widget<Icon>(
          find.descendant(of: _row(logId), matching: find.byIcon(icon)),
        );

    testWidgets('«Serve te» dal vivo è la mano ambra, il glifo che il '
        'pannello degli agenti dà a chi aspetta una risposta', (tester) async {
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
      await open(
        tester,
        a,
        tasks: [
          task(
            'bgtask:1',
            TaskStatus.needsInput,
            started: DateTime(2026, 11, 3, 3, 0, 4),
          ),
        ],
        extra: [_inSession()],
      );

      expect(_word(tester, 'a1-3'), 'Serve te');
      expect(glyphOf(tester, 'a1-3', AppIcons.hand).color, HudTheme.amber);
      expect(
        find.descendant(
          of: _row('a1-3'),
          matching: find.byIcon(AppIcons.triangleAlert),
        ),
        findsNothing,
      );
      // Il bordo di chi chiede te, pieno come quello di una fallita.
      expect(edgeOf(tester, 'a1-3'), HudTheme.amber.withValues(alpha: 0.45));
    });

    testWidgets('«Fermata a chiedere» è la stessa mano, neutra, col bordo '
        'delle esecuzioni chiuse', (tester) async {
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
      await open(
        tester,
        a,
        remembered: {
          'bgtask:1': {
            'outcome': 'stopped',
            'summary': 'Posso cancellare la cartella build/?',
          },
        },
      );

      expect(_word(tester, 'a1-3'), 'Fermata a chiedere');
      expect(
        glyphOf(tester, 'a1-3', AppIcons.hand).color,
        GraphNodeStyle.neutral,
      );
      expect(
        edgeOf(tester, 'a1-3'),
        GraphNodeStyle.neutral.withValues(alpha: 0.16),
      );
    });

    testWidgets('bloccata resta il triangolo ambra', (tester) async {
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          handedOff(
            'a1',
            'bgtask:1',
            at: DateTime(2026, 11, 3, 3),
            error: 'Bloccata dal controllo di sicurezza: comando distruttivo',
          ),
        ],
      );
      await open(
        tester,
        a,
        tasks: [
          task('bgtask:1', TaskStatus.failed, error: 'comando distruttivo'),
        ],
      );

      expect(_word(tester, 'a1-3'), 'Bloccata dal controllo di sicurezza');
      expect(
        glyphOf(tester, 'a1-3', AppIcons.triangleAlert).color,
        HudTheme.amber,
      );
      expect(
        find.descendant(of: _row('a1-3'), matching: find.byIcon(AppIcons.hand)),
        findsNothing,
      );
      expect(edgeOf(tester, 'a1-3'), HudTheme.amber.withValues(alpha: 0.45));
    });

    testWidgets('la tabella intera: per ogni esito il suo glifo, il suo tono '
        'e quanto tono prende il bordo', (tester) async {
      // Il bordo pieno (.45) a chi chiede te, meno (.35) a chi lavora, un
      // filo (.16) a chi è chiusa, .28 al lavanda di chi è stata fermata
      // da fuori. Prima scambiare due glifi, dipingere di rosso una
      // interrotta o d'ambra una in coda lasciava verde tutta la suite.
      const needsYou = 0.45, working = 0.35, settled = 0.16, outside = 0.28;
      final neutral = GraphNodeStyle.neutral;
      // id → (parola, glifo, tono, bordo); il glifo null per «In corso»,
      // dove gira la rotella.
      final table = <String, (String, IconData?, Color, double)>{
        'completata': ('Completata', AppIcons.check, HudTheme.ok, settled),
        'difetto': ('Fallita', AppIcons.close, HudTheme.danger, needsYou),
        'fuori': ('Fallita', AppIcons.unplug, neutral, outside),
        'fuori-memoria': ('Fallita', AppIcons.unplug, neutral, outside),
        'bloccata': (
          'Bloccata dal controllo di sicurezza',
          AppIcons.triangleAlert,
          HudTheme.amber,
          needsYou,
        ),
        'serve-te': ('Serve te', AppIcons.hand, HudTheme.amber, needsYou),
        'chiedeva': ('Fermata a chiedere', AppIcons.hand, neutral, settled),
        // In coda dopo un riavvio, senza il punto da cui ripartire.
        'riavvio': ('Fermata a chiedere', AppIcons.hand, neutral, settled),
        'interrotta': ('Interrotta', AppIcons.unplug, neutral, settled),
        'in-coda': (
          'In coda',
          AppIcons.hourglass,
          HudTheme.violetSoft,
          working,
        ),
        'in-corso': ('In corso', null, HudTheme.violetSoft, working),
        'consegnata': ('Affidata all\'agente', AppIcons.send, neutral, settled),
        'annullata': ('Annullata', AppIcons.circleStop, neutral, settled),
        'annullata-memoria': (
          'Annullata',
          AppIcons.circleStop,
          neutral,
          settled,
        ),
      };
      AutomationLog log(int i, String id, {String? taskId, String? error}) =>
          AutomationLog(
            id: 'a1-$id',
            automationId: 'a1',
            executionMode: AutomationMode.hybrid,
            status: error == null
                ? AutomationStatus.completed
                : AutomationStatus.failed,
            startTime: DateTime(2026, 11, 3, 6, 50 - i * 3),
            endTime: DateTime(2026, 11, 3, 6, 50 - i * 3),
            errorMessage: error,
            result: taskId == null ? null : {'agentTaskId': taskId},
          );
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          log(0, 'completata', taskId: 'bgtask:c'),
          log(1, 'difetto', error: 'rotta'),
          log(2, 'fuori', error: 'Connection refused'),
          log(3, 'fuori-memoria', taskId: 'bgtask:fm'),
          log(
            4,
            'bloccata',
            taskId: 'bgtask:b',
            error: 'Bloccata dal controllo di sicurezza: comando distruttivo',
          ),
          log(5, 'serve-te', taskId: 'bgtask:n'),
          log(6, 'chiedeva', taskId: 'bgtask:nm'),
          log(7, 'interrotta', taskId: 'bgtask:i'),
          log(8, 'in-coda', taskId: 'bgtask:q'),
          log(9, 'in-corso', taskId: 'bgtask:r'),
          log(10, 'consegnata', taskId: 'bgtask:h'),
          log(11, 'annullata', taskId: 'bgtask:x'),
          log(12, 'annullata-memoria', taskId: 'bgtask:xm'),
          log(13, 'riavvio', taskId: 'bgtask:nr'),
        ],
      );
      await open(
        tester,
        a,
        size: const Size(1100, 2800),
        // La rotella di «In corso» non si ferma mai.
        settle: false,
        extra: [
          _inSession(except: {'bgtask:nr'}),
        ],
        tasks: [
          task(
            'bgtask:c',
            TaskStatus.completed,
            started: DateTime(2026, 11, 3, 6, 50, 4),
            finished: DateTime(2026, 11, 3, 6, 51),
          ),
          task('bgtask:b', TaskStatus.failed, error: 'comando distruttivo'),
          task(
            'bgtask:n',
            TaskStatus.needsInput,
            started: DateTime(2026, 11, 3, 6, 35, 4),
          ),
          task(
            'bgtask:i',
            TaskStatus.interrupted,
            started: DateTime(2026, 11, 3, 6, 29, 4),
          ),
          task('bgtask:q', TaskStatus.queued),
          task(
            'bgtask:r',
            TaskStatus.running,
            started: DateTime(2026, 11, 3, 6, 23, 4),
          ),
          task(
            'bgtask:x',
            TaskStatus.cancelled,
            started: DateTime(2026, 11, 3, 6, 17, 4),
            finished: DateTime(2026, 11, 3, 6, 18),
          ),
          task(
            'bgtask:nr',
            TaskStatus.needsInput,
            started: DateTime(2026, 11, 3, 6, 11, 4),
          ),
        ],
        remembered: {
          'bgtask:fm': {
            'outcome': 'failed',
            'summary': 'Local LLM server not available.',
            'stopCode': 'backendUnavailable',
          },
          'bgtask:nm': {'outcome': 'stopped'},
          'bgtask:xm': {'outcome': 'cancelled', 'steps': '2'},
        },
      );

      for (final MapEntry(key: id, value: (word, icon, tone, edge))
          in table.entries) {
        final row = 'a1-$id';
        expect(_row(row), findsOneWidget, reason: id);
        expect(_word(tester, row), word, reason: id);
        if (icon == null) {
          // In corso: la rotella nel tono di chi lavora, mai la clessidra.
          final spinner = tester.widget<CircularProgressIndicator>(
            find.descendant(
              of: _row(row),
              matching: find.byType(CircularProgressIndicator),
            ),
          );
          expect(spinner.color, tone, reason: id);
          expect(
            find.descendant(
              of: _row(row),
              matching: find.byIcon(AppIcons.hourglass),
            ),
            findsNothing,
            reason: id,
          );
        } else {
          expect(glyphOf(tester, row, icon).color, tone, reason: id);
        }
        expect(edgeOf(tester, row), tone.withValues(alpha: edge), reason: id);
      }
      expect(
        find.descendant(
          of: _row('a1-in-coda'),
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
        reason: 'in coda la clessidra, ferma',
      );
    });
  });

  testWidgets('l\'ultima è fallita perché il motore era giù: «Esegui ora» la '
      'rifà da qui, e la nuova compare in cima', (tester) async {
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        runLog('a1', hour: 5, error: 'Connection refused'),
        runLog('a1', hour: 3, error: 'Connection refused'),
      ],
    );
    await open(tester, a);

    // Solo sulla più recente: quelle prima le ha già superate lei.
    final retry = _part('a1-5', 'retry');
    expect(retry, findsOneWidget);
    expect(_retries(), findsOneWidget);
    expect(
      find.descendant(of: retry, matching: find.text('Esegui ora')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: retry, matching: find.byIcon(AppIcons.play)),
      findsOneWidget,
    );

    await tester.tap(retry);
    await tester.pumpAndSettle();

    expect(
      containerOf(
        tester,
      ).read(backgroundAgentQueueProvider).tasks.map((t) => t.prompt),
      [_prompt],
    );
    expect(_words(tester), ['In coda', 'Fallita', 'Fallita']);
    // La più recente adesso è quella in coda: non c'è niente da rifare.
    expect(_retries(), findsNothing);
  });

  testWidgets('l\'ultima interrotta dalla chiusura dell\'app: «Esegui ora» '
      'anche lì', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(
      tester,
      a,
      tasks: [
        task(
          'bgtask:1',
          TaskStatus.interrupted,
          started: DateTime(2026, 11, 3, 3, 0, 3),
        ),
      ],
    );

    expect(_word(tester, 'a1-3'), 'Interrotta');
    expect(_part('a1-3', 'retry'), findsOneWidget);
  });

  testWidgets('l\'ultima si è fermata a chiedere e dopo un riavvio non si '
      'riprende più: «Esegui ora» la rifà da qui, legata all\'automazione', (
    tester,
  ) async {
    // «Ricomincia» del pannello degli agenti fa un compito nuovo che
    // l'automazione non vede: fuori dal suo storico e dalla sua guardia.
    // La coda del banco non sa mai riprendere, come quella vera dopo un
    // riavvio.
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:9')]);
    await open(
      tester,
      a,
      tasks: [
        task(
          'bgtask:9',
          TaskStatus.needsInput,
          started: DateTime(2026, 11, 3, 3, 0, 4),
          summary: 'Posso cancellare la cartella build/?',
        ),
      ],
    );

    expect(_word(tester, 'a1-3'), 'Fermata a chiedere');
    final retry = _part('a1-3', 'retry');
    expect(retry, findsOneWidget);
    expect(_retries(), findsOneWidget);
    // La domanda si rilegge ancora: la riga porta al pannello degli agenti.
    expect(_part('a1-3', 'open'), findsOneWidget);
    expect(_part('a1-3', 'reply'), findsNothing);

    await tester.tap(retry);
    await tester.pumpAndSettle();

    // Un'esecuzione nuova della stessa automazione, col suo compito, in
    // cima allo storico.
    final container = containerOf(tester);
    final fresh = container
        .read(automationControllerProvider)
        .logs
        .where((log) => log.automationId == 'a1' && log.id != 'a1-3')
        .toList();
    expect(fresh, hasLength(1));
    final taskId = agentTaskIdOf(fresh.single);
    expect(taskId, isNotNull);
    expect(taskId, isNot('bgtask:9'));
    final queued = container
        .read(backgroundAgentQueueProvider)
        .tasks
        .where((t) => t.id == taskId)
        .single;
    expect(queued.status, TaskStatus.queued);
    expect(queued.prompt, _prompt);
    expect(_row(fresh.single.id), findsOneWidget);
    expect(_words(tester), ['In coda', 'Fermata a chiedere']);
    // Al lavoro: niente da rifare finché non ha finito.
    expect(container.read(automationBusyProvider('a1')), isTrue);
    expect(_retries(), findsNothing);
  });

  group('«Esegui ora» non c\'è', () {
    testWidgets('quando l\'ultima è andata bene', (tester) async {
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          runLog('a1', hour: 5, taskId: 'bgtask:5'),
          runLog('a1', hour: 3, error: 'Connection refused'),
        ],
      );
      await open(
        tester,
        a,
        tasks: [
          task(
            'bgtask:5',
            TaskStatus.completed,
            started: DateTime(2026, 11, 3, 5, 0, 5),
            finished: DateTime(2026, 11, 3, 5, 1, 45),
          ),
        ],
      );

      expect(_word(tester, 'a1-5'), 'Completata');
      expect(_retries(), findsNothing);
    });

    testWidgets('quando è già al lavoro', (tester) async {
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [runLog('a1', hour: 5, error: 'Connection refused')],
      );
      await open(
        tester,
        a,
        extra: [automationBusyProvider.overrideWith((ref, id) => id == 'a1')],
      );

      expect(_word(tester, 'a1-5'), 'Fallita');
      expect(_retries(), findsNothing);
    });

    testWidgets('senza istruzione: rifarla fallirebbe e basta', (tester) async {
      final a = automation('a1', prompt: null);
      await bench.seed(
        [a],
        logs: [runLog('a1', hour: 5, error: 'Connection refused')],
      );
      await open(tester, a);

      expect(_word(tester, 'a1-5'), 'Fallita');
      expect(_retries(), findsNothing);
    });

    testWidgets('quando è fallita per un difetto suo: rifarla non cambia '
        'niente', (tester) async {
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 5, error: 'rotta')]);
      await open(tester, a);

      expect(_word(tester, 'a1-5'), 'Fallita');
      expect(_retries(), findsNothing);
    });
  });

  testWidgets('con la tastiera: il primo Tab porta a «Chiudi», il secondo '
      'alla riga, Invio la apre', (tester) async {
    final handle = tester.ensureSemantics();
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(tester, a, tasks: [task('bgtask:1', TaskStatus.queued)]);

    // La riga è un pulsante solo, con quello che mostra in una frase, e dove
    // porta nell'etichetta: su Linux il suggerimento non arriva a Orca.
    expect(
      tester.getSemantics(_row('a1-3')),
      isSemantics(
        label:
            'In coda, 4 h fa, 03/11 03:00. Aspetta il suo turno: una cosa '
            'alla volta sulla GPU. Apri il pannello degli agenti in '
            'background.',
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
      ),
    );
    expect(tester.getSemantics(_row('a1-3')).getSemanticsData().hint, isEmpty);

    // Il foglio tiene la tastiera: il fuoco non resta sulla pagina sotto.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focused(), 'auto.history.close');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(_focused(), 'auto.history.run.a1-3');

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(BackgroundAgentsPanel), findsOneWidget);
    handle.dispose();
  });

  testWidgets('mentre legge lo dice, poi mostra quello che ha letto', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed([a]);
    final slow = _SlowReads();
    await open(
      tester,
      a,
      settle: false,
      extra: [automationControllerProvider.overrideWith((ref) => slow)],
    );

    expect(find.text('Leggo lo storico…'), findsOneWidget);
    expect(find.text('Non è mai stata eseguita.'), findsNothing);

    slow.pending.complete(const []);
    await tester.pumpAndSettle();

    expect(find.text('Leggo lo storico…'), findsNothing);
    expect(find.text('Non è mai stata eseguita.'), findsOneWidget);
  });

  testWidgets('mai eseguita: lo dice, e la fa partire da qui', (tester) async {
    final a = automation('a1');
    await bench.seed([a]);
    await open(tester, a);

    expect(find.byKey(const ValueKey('auto.history.empty')), findsOneWidget);
    expect(find.text('Non è mai stata eseguita.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('auto.history.runNow')));
    await tester.pumpAndSettle();

    // La consegna compare qui, dal vivo: lo storico non è più vuoto.
    expect(find.byKey(const ValueKey('auto.history.empty')), findsNothing);
    final words = tester
        .widgetList<Text>(
          find.byWidgetPredicate(
            (w) =>
                w is Text &&
                w.key is ValueKey<String> &&
                (w.key! as ValueKey<String>).value.endsWith('.word'),
          ),
        )
        .map((t) => t.data)
        .toList();
    expect(words, ['In coda']);
  });

  testWidgets('mai eseguita e senza istruzione: niente «Esegui ora» che '
      'fallirebbe, il rimedio invece', (tester) async {
    final a = automation('a1', prompt: null);
    await bench.seed([a]);
    await open(tester, a);

    // Le parole della lista e della testata: «manca l'istruzione».
    expect(
      find.text('Non è mai stata eseguita: manca l\'istruzione.'),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('auto.history.runNow')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('auto.history.write')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('auto.history')), findsNothing);
    expect(fixed.map((x) => x.id), ['a1']);
  });

  group('l\'istruzione svuotata con le esecuzioni già lì: «Scrivi cosa deve '
      'fare» in cima', () {
    // La testata diceva «non partirà: manca l'istruzione» e c'era solo la
    // ✕: il rimedio lo offriva lo storico vuoto. E una fallita perché
    // mancava l'istruzione, col suo «Correggi», non ne nasce più: senza
    // istruzione l'automazione non parte.
    const write = ValueKey('auto.history.write');

    /// Lo storico di un'automazione con l'istruzione vuota ([prompt]) e due
    /// mattine andate bene.
    Future<void> openRuns(
      WidgetTester tester, {
      String? prompt = '',
      bool realFix = false,
      bool byKeyboard = false,
    }) async {
      final a = automation('a1', prompt: prompt);
      await bench.seed(
        [a],
        logs: [
          runLog('a1', hour: 5, taskId: 'bgtask:5'),
          runLog('a1', hour: 3, taskId: 'bgtask:3'),
        ],
      );
      await open(
        tester,
        a,
        realFix: realFix,
        byKeyboard: byKeyboard,
        tasks: [
          task(
            'bgtask:5',
            TaskStatus.completed,
            started: DateTime(2026, 11, 3, 5, 0, 5),
            finished: DateTime(2026, 11, 3, 5, 1, 45),
          ),
          task(
            'bgtask:3',
            TaskStatus.completed,
            started: DateTime(2026, 11, 3, 3, 0, 5),
            finished: DateTime(2026, 11, 3, 3, 1, 45),
          ),
        ],
      );
    }

    testWidgets('prima del primo giorno, senza frasi in più; chiude lo '
        'storico e apre l\'editor su «Cosa deve fare»', (tester) async {
      await openRuns(tester);

      expect(find.byKey(write), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(write),
          matching: find.text('Scrivi cosa deve fare'),
        ),
        findsOneWidget,
      );
      expect(
        tester.getRect(find.byKey(write)).bottom,
        lessThan(tester.getRect(_days().first).top),
      );
      expect(_words(tester), ['Completata', 'Completata']);
      // Il perché lo dice la testata, una volta.
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('auto.history.schedule')))
            .data,
        endsWith('non partirà: manca l\'istruzione'),
      );
      expect(find.byKey(const ValueKey('auto.history.empty')), findsNothing);

      await tester.tap(find.byKey(write));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.history')), findsNothing);
      expect(fixed.map((x) => x.id), ['a1']);
      expect(fixFocus, [AutomationEditorFocus.instruction]);
    });

    testWidgets('vero: l\'editor si apre col cursore su «Cosa deve fare»', (
      tester,
    ) async {
      await openRuns(tester, realFix: true);

      await tester.tap(find.byKey(write));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(find.byKey(const ValueKey('auto.history')), findsNothing);
      expect(find.byKey(const ValueKey('auto.editor.dialog')), findsOneWidget);
      expect(_focused(), 'auto.editor.instruction');
    });

    testWidgets('su Linux l\'apertura dice anche il rimedio e dove sta: la '
        'testata non arriva a Orca, e la più recente non lo dice', (
      tester,
    ) async {
      // Prima si sentiva solo «2 esecuzioni, la più recente completata», e
      // il fuoco andava sulla più recente: «Scrivi cosa deve fare», sopra di
      // lei, non lo sapeva nessuno.
      final heard = _listenWithFocus(tester);
      await openRuns(tester, byKeyboard: true);

      expect(heard, [
        (
          'Storico di «Controllo mattutino»: 2 esecuzioni, la più recente '
              'completata, 2 h fa. Manca l\'istruzione: «Scrivi cosa deve '
              'fare» è in cima.',
          'auto.history.run.a1-5',
        ),
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    testWidgets('dalla tastiera il fuoco va lo stesso sulla più recente; '
        'all\'indietro, il rimedio e poi «Chiudi»', (tester) async {
      await openRuns(tester, byKeyboard: true);
      expect(_focused(), 'auto.history.run.a1-5');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(_focused(), 'auto.history.write');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(_focused(), 'auto.history.close');
    });

    testWidgets('dall\'alto il Tab arriva prima al rimedio', (tester) async {
      await openRuns(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focused(), 'auto.history.close');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focused(), 'auto.history.write');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focused(), 'auto.history.run.a1-5');
    });

    testWidgets('con l\'istruzione al suo posto non c\'è', (tester) async {
      await openRuns(tester, prompt: _prompt);

      expect(_words(tester), ['Completata', 'Completata']);
      expect(find.byKey(write), findsNothing);
    });

    testWidgets('con una fallita perché mancava l\'istruzione basta il suo '
        '«Correggi»: i due non stanno mai insieme', (tester) async {
      // Una vecchia esecuzione, di quando un'automazione senza istruzione
      // partiva lo stesso.
      final a = automation('a1', prompt: null);
      await bench.seed(
        [a],
        logs: [
          runLog('a1', hour: 5, error: _noInstruction),
          runLog('a1', hour: 3, taskId: 'bgtask:3'),
        ],
      );
      await open(tester, a);

      expect(_part('a1-5', 'fix'), findsOneWidget);
      expect(find.byKey(write), findsNothing);
    });
  });

  group('mai eseguita ma già al lavoro: «Esegui ora» lavora come nelle '
      'righe', () {
    // Prima qui girava una rotella bianca da 14 px fissa: un altro segno
    // per la stessa cosa della riga, che col testo al doppio restava
    // piccola accanto al glifo cresciuto degli altri secondari.
    testWidgets('lo spinner viola tenue nel posto del glifo', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await open(
        tester,
        a,
        settle: false,
        extra: [automationBusyProvider.overrideWith((ref, id) => id == 'a1')],
      );

      final run = find.byKey(const ValueKey('auto.history.runNow'));
      expect(tester.widget<ButtonStyleButton>(run).enabled, isFalse);
      final spinner = find.descendant(
        of: run,
        matching: find.byKey(const ValueKey('auto.history.working.spinner')),
      );
      expect(spinner, findsOneWidget);
      // Il glifo del secondario è 16: l'anello dentro, 1 px d'aria per lato.
      expect(tester.getSize(spinner), const Size(14, 14));
      final ring = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: spinner,
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(ring.value, isNull);
      expect(ring.color, HudTheme.violetSoft);
      expect(ring.strokeWidth, 2);
    });

    testWidgets('fermo, l\'anello a tre quarti; cresce col testo come il '
        'glifo che sostituisce', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final a = automation('a1');
      await bench.seed([a]);
      await open(
        tester,
        a,
        extra: [
          automationBusyProvider.overrideWith((ref, id) => id == 'a1'),
          extendedSettingsProvider.overrideWith(
            (ref) =>
                _Settings(const ExtendedAppSettings(powerSaveEnabled: true)),
          ),
        ],
      );

      final still = find.descendant(
        of: find.byKey(const ValueKey('auto.history.runNow')),
        matching: find.byKey(const ValueKey('auto.history.working.still')),
      );
      expect(still, findsOneWidget);
      // A 2× il glifo del secondario è 32.
      expect(tester.getSize(still), const Size(30, 30));
      final ring = tester.widget<CircularProgressIndicator>(
        find.descendant(
          of: still,
          matching: find.byType(CircularProgressIndicator),
        ),
      );
      expect(ring.value, 0.75);
      expect(ring.color, HudTheme.violetSoft);
    });
  });

  testWidgets('eliminata mentre lo storico è aperto: lo dice, e le '
      'esecuzioni lette prima se ne vanno con lei', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, error: 'rotta')]);
    await open(tester, a);
    expect(_row('a1-3'), findsOneWidget);

    await containerOf(
      tester,
    ).read(automationControllerProvider.notifier).deleteAutomation('a1');
    await tester.pumpAndSettle();

    expect(_row('a1-3'), findsNothing);
    expect(find.text('È stata eliminata, con il suo storico.'), findsOneWidget);
  });

  testWidgets('con più esecuzioni del limite mostra le ultime e lo dice', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed(
      [a],
      logs: [
        for (var h = 0; h < 22; h++) runLog('a1', hour: h, error: 'rotta $h'),
      ],
    );
    await open(tester, a);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('auto.history.more')),
      400,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('auto.history.list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('Mostro le ultime 20 esecuzioni.'), findsOneWidget);
    // Le più vecchie due restano fuori.
    expect(_row('a1-1'), findsNothing);
    expect(_row('a1-0'), findsNothing);
  });

  testWidgets('aperto vuoto, poi più esecuzioni del limite dal vivo: lo '
      'dice lo stesso, anche se il disco era stato letto vuoto', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed([a]);
    await open(
      tester,
      a,
      extra: [
        automationControllerProvider.overrideWith((ref) => _FailingRuns()),
      ],
    );
    expect(find.byKey(const ValueKey('auto.history.empty')), findsOneWidget);

    final controller = containerOf(
      tester,
    ).read(automationControllerProvider.notifier);
    for (var i = 0; i < kHistoryLimit + 1; i++) {
      expect(await controller.executeAutomation('a1'), RunStart.failed);
    }
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('auto.history.list')), findsOneWidget);

    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('auto.history.more')),
      400,
      scrollable: find.descendant(
        of: find.byKey(const ValueKey('auto.history.list')),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('Mostro le ultime 20 esecuzioni.'), findsOneWidget);
  });

  testWidgets('un errore di lettura non si traveste da storico vuoto, e '
      '«Riprova» rilegge', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, error: 'rotta')]);
    await open(
      tester,
      a,
      extra: [
        automationControllerProvider.overrideWith((ref) => _FlakyReads(1)),
      ],
    );

    expect(
      find.text(
        'Non riesco a leggere lo storico: il database è occupato da un altro '
        'processo.',
      ),
      findsOneWidget,
    );
    // Il nome della classe e il codice di sqflite non si leggono: stanno
    // sotto «Dettagli tecnici».
    expect(
      _visibleTexts(tester, find.byKey(const ValueKey('auto.history.error'))),
      everyElement(
        allOf(isNot(contains('Exception')), isNot(contains('SQLITE'))),
      ),
    );
    expect(find.text('Non è mai stata eseguita.'), findsNothing);
    expect(_row('a1-3'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('auto.history.retry')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('auto.history.error')), findsNothing);
    expect(_row('a1-3'), findsOneWidget);
  });

  testWidgets('un errore vero di sqflite: la frase in italiano, il testo '
      'grezzo sotto «Dettagli tecnici»', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, error: 'rotta')]);
    await open(
      tester,
      a,
      // Dopo che il controller ha letto: la lettura dello storico trova il
      // database senza la sua tabella, e sqflite risponde con il nome della
      // classe, il codice e l'SQL.
      beforeTap: () => bench.db.execute('DROP TABLE automation_logs'),
    );

    final error = find.byKey(const ValueKey('auto.history.error'));
    expect(
      find.text(
        'Non riesco a leggere lo storico: il database delle automazioni ha '
        'dato un errore.',
      ),
      findsOneWidget,
    );
    expect(
      _visibleTexts(tester, error),
      everyElement(
        allOf(isNot(contains('Exception(')), isNot(contains('SELECT'))),
      ),
    );
    expect(find.byKey(const ValueKey('auto.history.error.raw')), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey('auto.history.error.technical')),
    );
    await tester.pumpAndSettle();

    final raw = tester.widget<SelectableText>(
      find.descendant(
        of: find.byKey(const ValueKey('auto.history.error.raw')),
        matching: find.byType(SelectableText),
      ),
    );
    expect(raw.data, contains('no such table: automation_logs'));
    expect(find.byKey(const ValueKey('auto.history.retry')), findsOneWidget);
  });

  group('col tema compatto di Linux, che stringe i pulsanti di Material a '
      '32', () {
    setUp(() {
      final before = AppTheme.darkTheme;
      AppTheme.darkTheme = before.copyWith(
        visualDensity: VisualDensity.compact,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );
      addTearDown(() => AppTheme.darkTheme = before);
    });

    void expectTarget(WidgetTester tester, String key) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.height, greaterThanOrEqualTo(40), reason: key);
      expect(size.width, greaterThanOrEqualTo(40), reason: key);
    }

    testWidgets('«Riprova», «Dettagli tecnici» e «Chiudi» restano bersagli '
        'da 40', (tester) async {
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 3, error: 'rotta')]);
      await open(
        tester,
        a,
        extra: [
          automationControllerProvider.overrideWith((ref) => _FlakyReads(1)),
        ],
      );

      for (final key in [
        'auto.history.retry',
        'auto.history.error.technical',
        'auto.history.close',
      ]) {
        expectTarget(tester, key);
      }
    });

    testWidgets('«Esegui ora» dello storico vuoto, anche', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a);
      expectTarget(tester, 'auto.history.runNow');
    });

    testWidgets('«Scrivi cosa deve fare» sopra le esecuzioni, anche', (
      tester,
    ) async {
      final a = automation('a1', prompt: '');
      await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:3')]);
      await open(tester, a);
      expectTarget(tester, 'auto.history.write');
    });

    testWidgets('«Correggi» e i «Dettagli tecnici» di una riga, anche', (
      tester,
    ) async {
      final a = automation('a1', prompt: null);
      await bench.seed(
        [a],
        logs: [runLog('a1', hour: 3, error: _noInstruction)],
      );
      await open(tester, a);
      expectTarget(tester, 'auto.history.run.a1-3.fix');
      expectTarget(tester, 'auto.history.run.a1-3.technical');
    });

    testWidgets('«Esegui ora» e «Rispondi» di una riga, anche', (tester) async {
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          runLog('a1', hour: 5, error: 'Connection refused'),
          runLog('a1', hour: 3, taskId: 'bgtask:1'),
        ],
      );
      await open(
        tester,
        a,
        tasks: [
          task(
            'bgtask:1',
            TaskStatus.needsInput,
            started: DateTime(2026, 11, 3, 3, 0, 4),
          ),
        ],
        extra: [_inSession()],
      );
      expectTarget(tester, 'auto.history.run.a1-5.retry');
      expectTarget(tester, 'auto.history.run.a1-3.reply');
    });
  });

  testWidgets('Esc chiude lo storico', (tester) async {
    final a = automation('a1');
    await bench.seed([a]);
    await open(tester, a);
    expect(find.byKey(const ValueKey('auto.history')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('auto.history')), findsNothing);
  });

  testWidgets('«Chiudi (Esc)» chiude lo storico', (tester) async {
    final a = automation('a1');
    await bench.seed([a]);
    await open(tester, a);

    expect(findTooltip('Chiudi (Esc)'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('auto.history.close')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('auto.history')), findsNothing);
  });

  testWidgets(
    '«Chiudi» ha un nome anche per Orca: un\'etichetta, e il suggerimento '
    'resta per chi guarda',
    (tester) async {
      final handle = tester.ensureSemantics();
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a);

      final close = find.byKey(const ValueKey('auto.history.close'));
      // Su Linux il motore passa ad ATK solo etichetta e valore: un nome che
      // stava solo nel suggerimento non arrivava.
      final node = tester.getSemantics(close);
      expect(node.label, 'Chiudi lo storico');
      expect(node.getSemanticsData().tooltip, isEmpty);
      expect(
        node,
        isSemantics(isButton: true, hasTapAction: true, isFocusable: true),
      );

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(tester.getCenter(close));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Chiudi (Esc)'), findsOneWidget);
      handle.dispose();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('col testo al doppio i glifi crescono con le parole', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final a = automation('a1', prompt: null);
    await bench.seed(
      [a],
      logs: [
        runLog('a1', hour: 5, error: _noInstruction),
        runLog('a1', hour: 4, taskId: 'bgtask:4'),
      ],
    );
    await open(
      tester,
      a,
      tasks: [
        task(
          'bgtask:4',
          TaskStatus.completed,
          started: DateTime(2026, 11, 3, 4, 0, 5),
          finished: DateTime(2026, 11, 3, 4, 1, 45),
        ),
      ],
    );
    expect(tester.takeException(), isNull);

    Size glyph(Finder of, IconData icon) =>
        tester.getSize(find.descendant(of: of, matching: find.byIcon(icon)));

    // Il glifo dell'esito (18) e la sua colonna (20).
    expect(glyph(_row('a1-5'), AppIcons.close).width, greaterThanOrEqualTo(36));
    expect(glyph(_row('a1-4'), AppIcons.check), const Size(36, 36));
    // «Chiudi» (18, come la ✕ dell'editor) e il glifo della testata (20).
    expect(
      glyph(find.byKey(const ValueKey('auto.history.close')), AppIcons.close),
      const Size(36, 36),
    );
    // E il pulsante con lei, con l'aria della ✕ dell'editor (8 per lato):
    // i due «Chiudi» dell'area grandi uguali anche col testo ingrandito.
    expect(
      tester.getSize(find.byKey(const ValueKey('auto.history.close'))),
      const Size(52, 52),
    );
    expect(
      glyph(find.byKey(const ValueKey('auto.history')), AppIcons.history),
      const Size(40, 40),
    );
    // «Correggi» e «Dettagli tecnici» (16), la durata (14), la freccia (16).
    expect(glyph(_part('a1-5', 'fix'), AppIcons.squarePen), const Size(32, 32));
    expect(
      glyph(_part('a1-5', 'technical'), AppIcons.chevronRight),
      const Size(32, 32),
    );
    expect(glyph(_row('a1-4'), AppIcons.timer), const Size(28, 28));
    expect(tester.getSize(_part('a1-4', 'open')), const Size(32, 32));
  });

  testWidgets('col testo al doppio crescono anche i glifi di attesa, '
      'dell\'errore e del vuoto', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final a = automation('a1');
    await bench.seed([a]);
    final slow = _SlowReads();
    await open(
      tester,
      a,
      settle: false,
      extra: [automationControllerProvider.overrideWith((ref) => slow)],
    );

    final loading = find.descendant(
      of: find.byKey(const ValueKey('auto.history.loading')),
      matching: find.byType(CircularProgressIndicator),
    );
    expect(tester.getSize(loading), const Size(32, 32));

    slow.pending.complete(const []);
    await tester.pumpAndSettle();
    // Il glifo (18) nella sua colonna (20), che lo stringe in larghezza:
    // la colonna di quello della testata, che cresce con lui.
    expect(
      tester.getSize(
        find.descendant(
          of: find.byKey(const ValueKey('auto.history.empty')),
          matching: find.byIcon(AppIcons.history),
        ),
      ),
      const Size(40, 36),
    );
  });

  testWidgets('col testo al doppio cresce il glifo di un errore di lettura', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final a = automation('a1');
    await bench.seed([a]);
    await open(
      tester,
      a,
      extra: [
        automationControllerProvider.overrideWith((ref) => _FlakyReads(1)),
      ],
    );

    expect(
      tester.getSize(
        find.descendant(
          of: find.byKey(const ValueKey('auto.history.error')),
          matching: find.byIcon(AppIcons.xCircle),
        ),
      ),
      const Size(40, 36),
    );
  });

  testWidgets('con il tema chiaro di sistema il foglio resta notte', (
    tester,
  ) async {
    final a = automation('a1');
    await bench.seed([a]);
    await open(tester, a, theme: ThemeMode.light);

    final inside = tester.element(
      find.byKey(const ValueKey('auto.history.close')),
    );
    expect(Theme.of(inside).brightness, Brightness.dark);
  });

  testWidgets('con il risparmio energia la rotella di una in corso sta '
      'ferma', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(
      tester,
      a,
      tasks: [
        task('bgtask:1', TaskStatus.running, started: DateTime(2026, 11, 3, 3)),
      ],
      extra: [
        extendedSettingsProvider.overrideWith(
          (ref) => _Settings(const ExtendedAppSettings(powerSaveEnabled: true)),
        ),
      ],
    );

    expect(_word(tester, 'a1-3'), 'In corso');
    final spinner = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: _row('a1-3'),
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(spinner.value, 0.75);
  });

  testWidgets('con il movimento ridotto di sistema la rotella sta ferma', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(
      tester,
      a,
      tasks: [
        task('bgtask:1', TaskStatus.running, started: DateTime(2026, 11, 3, 3)),
      ],
    );

    final spinner = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: _row('a1-3'),
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(spinner.value, 0.75);
  });

  testWidgets('senza movimento ridotto la rotella gira', (tester) async {
    final a = automation('a1');
    await bench.seed([a], logs: [runLog('a1', hour: 3, taskId: 'bgtask:1')]);
    await open(
      tester,
      a,
      settle: false,
      tasks: [
        task('bgtask:1', TaskStatus.running, started: DateTime(2026, 11, 3, 3)),
      ],
    );

    final spinner = tester.widget<CircularProgressIndicator>(
      find.descendant(
        of: _row('a1-3'),
        matching: find.byType(CircularProgressIndicator),
      ),
    );
    expect(spinner.value, isNull);
  });

  group('il foglio compare fermo col risparmio energia o il movimento '
      'ridotto', () {
    // Il risparmio energia si legge quando il foglio si apre: la
    // sostituzione sta sopra la pagina che lo apre.
    double risen(WidgetTester tester) => ModalRoute.of(
      tester.element(find.byKey(const ValueKey('auto.history'))),
    )!.animation!.value;

    testWidgets('col risparmio energia è tutto su al primo fotogramma', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed([a]);
      await open(
        tester,
        a,
        firstFrame: true,
        extra: [
          extendedSettingsProvider.overrideWith(
            (ref) =>
                _Settings(const ExtendedAppSettings(powerSaveEnabled: true)),
          ),
        ],
      );
      expect(risen(tester), 1);
    });

    testWidgets('col movimento ridotto di sistema, anche', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a, firstFrame: true);
      expect(risen(tester), 1);
    });

    testWidgets('senza, sale', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a, firstFrame: true);
      expect(risen(tester), lessThan(1));
      await tester.pumpAndSettle();
      expect(risen(tester), 1);
    });
  });

  group('«Dettagli tecnici» dice se sono aperti', () {
    final linux = TargetPlatformVariant.only(TargetPlatform.linux);

    testWidgets('su Linux nell\'etichetta, l\'unica cosa che arriva a Orca: '
        'su una riga', (tester) async {
      final handle = tester.ensureSemantics();
      final a = automation('a1', prompt: null);
      await bench.seed(
        [a],
        logs: [runLog('a1', hour: 3, error: _noInstruction)],
      );
      await open(tester, a);

      final details = _part('a1-3', 'technical');
      // Il nodo del pulsante, con le parole che vi confluiscono.
      String said() => tester.getSemantics(details).getSemanticsData().label;

      expect(said(), 'Dettagli tecnici, chiusi');
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(said(), 'Dettagli tecnici, aperti');
      handle.dispose();
    }, variant: linux);

    testWidgets('su Linux, anche sotto un errore di lettura', (tester) async {
      final handle = tester.ensureSemantics();
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 3, error: 'rotta')]);
      await open(
        tester,
        a,
        extra: [
          automationControllerProvider.overrideWith((ref) => _FlakyReads(1)),
        ],
      );

      final details = find.byKey(
        const ValueKey('auto.history.error.technical'),
      );
      String said() => tester.getSemantics(details).getSemanticsData().label;

      expect(said(), 'Dettagli tecnici, chiusi');
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(said(), 'Dettagli tecnici, aperti');
      handle.dispose();
    }, variant: linux);

    testWidgets('altrove il nome resta quello, e lo stato è aperto o chiuso', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final a = automation('a1', prompt: null);
      await bench.seed(
        [a],
        logs: [runLog('a1', hour: 3, error: _noInstruction)],
      );
      await open(tester, a);

      final details = _part('a1-3', 'technical');
      expect(
        tester.getSemantics(details),
        isSemantics(
          label: 'Dettagli tecnici',
          hasExpandedState: true,
          isExpanded: false,
        ),
      );
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(details),
        isSemantics(
          label: 'Dettagli tecnici',
          hasExpandedState: true,
          isExpanded: true,
        ),
      );
      handle.dispose();
    });
  });

  group('«Esegui ora» dallo storico: niente toast sotto il foglio', () {
    // Il toast finiva sotto la barriera del foglio: «Segui» non si
    // toccava, il Tab non ci arrivava, su Android non era nemmeno nella
    // semantica; e su Linux un gesto si sentiva due volte, dal toast e
    // dalla riga nuova.
    final linux = TargetPlatformVariant.only(TargetPlatform.linux);

    testWidgets('su Linux, dalla più recente, si sente una volta: la riga '
        'nuova', (tester) async {
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [runLog('a1', hour: 5, error: 'Connection refused')],
      );
      await open(tester, a);
      final announced = _listenToAnnouncements(tester);

      await tester.tap(_part('a1-5', 'retry'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.toast')), findsNothing);
      // L'ora è quella vera della partenza: la dà il controller.
      expect(announced, [matches(r'^Esecuzione delle \d\d:\d\d: in coda\.$')]);
    }, variant: linux);

    testWidgets('su Linux, dallo storico vuoto, anche', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a);
      final announced = _listenToAnnouncements(tester);

      await tester.tap(find.byKey(const ValueKey('auto.history.runNow')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.toast')), findsNothing);
      // L'ora è quella vera della partenza: la dà il controller.
      expect(announced, [matches(r'^Esecuzione delle \d\d:\d\d: in coda\.$')]);
    }, variant: linux);

    testWidgets('già al lavoro: una frase, anche dove le regioni vive '
        'arrivano, perché nessuna riga nuova la dice', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await open(
        tester,
        a,
        extra: [
          automationControllerProvider.overrideWith((ref) => _AlreadyRunning()),
        ],
      );
      final announced = _listenToAnnouncements(tester);

      await tester.tap(find.byKey(const ValueKey('auto.history.runNow')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.toast')), findsNothing);
      expect(announced, [
        '«Controllo mattutino» è già al lavoro: il suo compito è in coda o '
            'in corso.',
      ]);
    });
  });

  group('aperto dalla tastiera, il fuoco va su un\'esecuzione', () {
    // Prima Ctrl+H apriva il foglio col fuoco sul suo involucro: nessun
    // controllo acceso, nessun anello, e il primo Tab andava a «Chiudi».
    testWidgets('Ctrl+H: il fuoco sulla più recente che si apre', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          runLog('a1', hour: 6, error: 'rotta'),
          runLog('a1', hour: 5, taskId: 'bgtask:5'),
          runLog('a1', hour: 3, taskId: 'bgtask:3'),
        ],
      );
      await open(
        tester,
        a,
        byKeyboard: true,
        tasks: [
          task('bgtask:5', TaskStatus.queued),
          task('bgtask:3', TaskStatus.queued),
        ],
      );

      // La fallita delle 06 non porta da nessuna parte: la prima che si
      // apre è quella delle 05.
      expect(_focused(), 'auto.history.run.a1-5');
    });

    testWidgets('senza un\'esecuzione da aprire, su «Chiudi»', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a, byKeyboard: true);
      expect(_focused(), 'auto.history.close');
    });

    testWidgets('con un clic resta com\'era: il fuoco sul foglio, nessun '
        'anello', (tester) async {
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 5, taskId: 'bgtask:5')]);
      await open(tester, a, tasks: [task('bgtask:5', TaskStatus.queued)]);

      final scope = FocusScope.of(
        tester.element(find.byKey(const ValueKey('auto.history'))),
      );
      expect(FocusManager.instance.primaryFocus, scope);
      expect(_focused(), isNull);
    });

    testWidgets('su Linux l\'apertura si sente una volta, dopo il fuoco', (
      tester,
    ) async {
      final heard = _listenWithFocus(tester);
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [
          runLog('a1', hour: 5, taskId: 'bgtask:5'),
          runLog('a1', hour: 3, error: 'rotta'),
        ],
      );
      await open(
        tester,
        a,
        byKeyboard: true,
        tasks: [task('bgtask:5', TaskStatus.queued)],
      );
      await tester.pump(const Duration(seconds: 1));

      expect(heard, [
        (
          'Storico di «Controllo mattutino»: 2 esecuzioni, la più recente in '
              'coda, 2 h fa.',
          'auto.history.run.a1-5',
        ),
      ]);
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));
  });

  group('il tasto tenuto giù che apre lo storico non apre altro', () {
    // Aperto da un tasto, il fuoco va sulla più recente; il tasto è ancora
    // giù, e alla sua prima ripetizione la apriva: un secondo foglio sopra
    // lo storico.
    for (final (name, key) in [
      ('Invio', LogicalKeyboardKey.enter),
      ('Invio del tastierino', LogicalKeyboardKey.numpadEnter),
      ('Spazio', LogicalKeyboardKey.space),
    ]) {
      for (final reduced in [false, true]) {
        final motion = reduced ? 'col movimento ridotto' : 'col movimento';
        testWidgets('$name, $motion: un foglio solo; premuto di nuovo, apre '
            'l\'esecuzione', (tester) async {
          if (reduced) {
            tester.platformDispatcher.accessibilityFeaturesTestValue =
                const FakeAccessibilityFeatures(disableAnimations: true);
            addTearDown(
              tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
            );
          }
          final sheets = _Sheets();
          final a = automation('a1');
          await bench.seed(
            [a],
            logs: [runLog('a1', hour: 5, taskId: 'bgtask:5')],
          );
          await open(
            tester,
            a,
            tasks: [task('bgtask:5', TaskStatus.queued)],
            observers: [sheets],
            // Col fuoco su «apri», il tasto giù: lo storico legge i tasti
            // tenuti, e si apre come dalla tastiera.
            gesture: () async {
              await tester.sendKeyEvent(LogicalKeyboardKey.tab);
              await tester.pump();
              await tester.sendKeyDownEvent(key);
            },
          );
          expect(sheets.opened, 1);
          expect(_focused(), 'auto.history.run.a1-5');

          for (var i = 0; i < 3; i++) {
            await tester.sendKeyRepeatEvent(key);
            await tester.pumpAndSettle();
          }
          await tester.sendKeyUpEvent(key);
          await tester.pumpAndSettle();

          expect(sheets.opened, 1);
          expect(find.byType(BackgroundAgentsPanel), findsNothing);
          expect(_focused(), 'auto.history.run.a1-5');

          // Una pressione nuova, invece, la apre.
          await tester.sendKeyEvent(key);
          await tester.pumpAndSettle();
          expect(sheets.opened, 2);
          expect(find.byType(BackgroundAgentsPanel), findsOneWidget);
        });
      }
    }
  });

  group('il fuoco resta dove eri', () {
    testWidgets('«Esegui ora» dalla tastiera nello storico vuoto: il fuoco '
        'va all\'esecuzione che compare, non su «Chiudi»', (tester) async {
      final a = automation('a1');
      await bench.seed([a]);
      await open(tester, a);

      await _tabTo(tester, 'auto.history.runNow');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(_words(tester), ['In coda']);
      final focused = _focused();
      expect(focused, startsWith('auto.history.run.a1-'));
      expect(focused, isNot('auto.history.close'));
    });

    testWidgets('«Esegui ora» dalla tastiera sulla più recente: il fuoco va '
        'a quella nuova', (tester) async {
      final a = automation('a1');
      await bench.seed(
        [a],
        logs: [runLog('a1', hour: 5, error: 'Connection refused')],
      );
      await open(tester, a);

      await _tabTo(tester, 'auto.history.run.a1-5.retry');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(_words(tester), ['In coda', 'Fallita']);
      final focused = _focused();
      expect(focused, startsWith('auto.history.run.a1-'));
      expect(focused, isNot('auto.history.run.a1-5'));
      expect(focused, isNot('auto.history.close'));
    });

    testWidgets('«Riprova» resta dov\'è mentre rilegge, «Riprovo…», e tiene '
        'il fuoco; premuto di nuovo non rilegge due volte', (tester) async {
      final reads = _FailsThenWaits();
      final a = automation('a1');
      await bench.seed([a]);
      await open(
        tester,
        a,
        extra: [automationControllerProvider.overrideWith((ref) => reads)],
      );

      await _tabTo(tester, 'auto.history.retry');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      final retry = find.byKey(const ValueKey('auto.history.retry'));
      expect(
        find.descendant(of: retry, matching: find.text('Riprovo…')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('auto.history.loading')), findsNothing);
      expect(_focused(), 'auto.history.retry');

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(reads.reads, 2);

      reads.pending.complete(const []);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('auto.history.empty')), findsOneWidget);
      // Niente da aprire: «Chiudi», non il vuoto.
      expect(_focused(), 'auto.history.close');
    });

    testWidgets('«Riprova» che fallisce di nuovo tiene il fuoco', (
      tester,
    ) async {
      final a = automation('a1');
      await bench.seed([a], logs: [runLog('a1', hour: 3, error: 'rotta')]);
      await open(
        tester,
        a,
        extra: [
          automationControllerProvider.overrideWith((ref) => _FlakyReads(2)),
        ],
      );

      await _tabTo(tester, 'auto.history.retry');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('auto.history.error')), findsOneWidget);
      expect(_focused(), 'auto.history.retry');
    });
  });

  testWidgets('col Tab l\'anello di un\'esecuzione non finisce mai sotto la '
      'sfumatura dei bordi', (tester) async {
    // La sfumatura è alta 24: prima il Tab scopriva una riga col bordo
    // basso proprio sul bordo della lista, e l'anello svaniva nel fondo.
    final a = automation('a1');
    const count = 16;
    await bench.seed(
      [a],
      logs: [
        for (var i = 0; i < count; i++)
          AutomationLog(
            id: 'a1-$i',
            automationId: 'a1',
            executionMode: AutomationMode.hybrid,
            status: AutomationStatus.completed,
            startTime: DateTime(2026, 11, 3, 6, 59 - i),
            endTime: DateTime(2026, 11, 3, 6, 59 - i),
            result: {'agentTaskId': 'bgtask:$i'},
          ),
      ],
    );
    await open(
      tester,
      a,
      size: const Size(1100, 760),
      remembered: {
        for (var i = 0; i < count; i++) 'bgtask:$i': {'outcome': 'completed'},
      },
    );
    final list = find.byKey(const ValueKey('auto.history.list'));

    /// La riga col fuoco sta tutta fuori dalle sfumature.
    void clear(String key) {
      final row = tester.getRect(find.byKey(ValueKey(key)));
      final view = tester.getRect(list);
      expect(row.top, greaterThanOrEqualTo(view.top + 24 - 0.01), reason: key);
      expect(
        row.bottom,
        lessThanOrEqualTo(view.bottom - 24 + 0.01),
        reason: key,
      );
    }

    await _tabTo(tester, 'auto.history.run.a1-0');
    clear('auto.history.run.a1-0');
    // L'ultima tocca il fondo della lista, che lì non sfuma più.
    for (var i = 1; i < count - 1; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focused(), 'auto.history.run.a1-$i');
      final row = tester.getRect(_row('a1-$i'));
      final view = tester.getRect(list);
      expect(
        row.bottom,
        lessThanOrEqualTo(view.bottom - 24 + 0.01),
        reason: 'a1-$i',
      );
      expect(row.top, greaterThanOrEqualTo(view.top), reason: 'a1-$i');
    }
    for (var i = count - 3; i >= 0; i--) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(_focused(), 'auto.history.run.a1-$i');
      final row = tester.getRect(_row('a1-$i'));
      final view = tester.getRect(list);
      expect(
        row.top,
        greaterThanOrEqualTo(view.top + 24 - 0.01),
        reason: 'a1-$i',
      );
    }

    // Da «Chiudi», all'indietro, il fuoco torna in fondo alla lista: anche
    // lì la riga si scopre. Prima restava sotto il bordo, fuori vista.
    for (var i = 0; i < 2; i++) {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      if (i == 0) expect(_focused(), 'auto.history.close');
    }
    expect(_focused(), startsWith('auto.history.run.'));
    clear(_focused()!);
  });

  testWidgets('aperto con un clic, all\'indietro: la riga dove il fuoco '
      'arriva si scopre fuori dalle sfumature', (tester) async {
    // Il primo Shift+Tab lo fa il navigatore, con la sua regola: portava il
    // fuoco sull'ultima riga costruita, sotto il bordo, fuori vista.
    final a = automation('a1');
    const count = 16;
    await bench.seed(
      [a],
      logs: [
        for (var i = 0; i < count; i++)
          AutomationLog(
            id: 'a1-$i',
            automationId: 'a1',
            executionMode: AutomationMode.hybrid,
            status: AutomationStatus.completed,
            startTime: DateTime(2026, 11, 3, 6, 59 - i),
            endTime: DateTime(2026, 11, 3, 6, 59 - i),
            result: {'agentTaskId': 'bgtask:$i'},
          ),
      ],
    );
    await open(
      tester,
      a,
      size: const Size(1100, 760),
      remembered: {
        for (var i = 0; i < count; i++) 'bgtask:$i': {'outcome': 'completed'},
      },
    );

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();

    final focused = _focused()!;
    expect(focused, startsWith('auto.history.run.'));
    final row = tester.getRect(find.byKey(ValueKey(focused)));
    final view = tester.getRect(
      find.byKey(const ValueKey('auto.history.list')),
    );
    expect(row.top, greaterThanOrEqualTo(view.top + 24 - 0.01));
    expect(row.bottom, lessThanOrEqualTo(view.bottom - 24 + 0.01));
  });

  testWidgets('«Chiudi»: la ✕ da 18 nel corpo dell\'area, come quella '
      'dell\'editor', (tester) async {
    final a = automation('a1');
    await bench.seed([a]);
    await open(tester, a);

    final glyph = find.descendant(
      of: find.byKey(const ValueKey('auto.history.close')),
      matching: find.byIcon(AppIcons.close),
    );
    expect(tester.getSize(glyph), const Size(18, 18));
    final ink = tester
        .widget<RichText>(
          find.descendant(of: glyph, matching: find.byType(RichText)),
        )
        .text
        .style!
        .color;
    expect(ink, AutomationInk.body);
    // Il bersaglio resta da 40.
    expect(
      tester.getSize(find.byKey(const ValueKey('auto.history.close'))),
      const Size(40, 40),
    );
  });
}
